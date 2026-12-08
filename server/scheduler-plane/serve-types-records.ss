;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fixed-Slot Gerbil v0.19 Typed Serving Records, Request Lifecycle Mailbox,
;;; Transactional SSE Buffer, and Live Fact-Dependency Binding Helpers
;;; (`server/scheduler-plane/serve-types-records.ss`, split from `server/scheduler-plane/serve-types.ss`).

(import :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/sampler-config
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/epistemic-plane/plan-repair
        :tao3k/kontinuum/server/kv-tiering-plane/kv-scope
        :tao3k/kontinuum/server/kv-tiering-plane/graph-kv-serve
        :tao3k/kontinuum/server/kv-tiering-plane/checkpoint-protocol)

(export (struct-out pinned-session)
        (struct-out fanout-group)
        (struct-out gen-req)
        (struct-out server-state)
        req-needs-host-sampler?
        fanout-push-event!
        fanout-pop-event-timeout!
        env-int
        remove-eq
        shared-prefix-len
        take-recent-ids
        resolve-model-identity
        make-hbm-pinned-session
        req-push-event!
        req-pop-event!
        req-pop-event-timeout!
        req-egress-stats
        req-cancel!
        req-cancelled-now?
        enqueue-request!
        drain-server-ingress!
        server-ingress-pending?
        server-ingress-sleeping?
        server-ingress-set-sleeping!
        server-ingress-stats
        server-shutting-down?
        request-server-shutdown!
        reset-server-shutdown!
        reclaim-req-resources!
        flush-sse-buf!
        discard-sse-buf!
        req-consume-fact-invalidation!
        bind-req-fact-dep!
        bind-contract-watch-facts!)

(def (env-int (name : :string) (default-val : :fixnum))
  => :fixnum
  (let ((s (getenv name #f)))
    (if s
      (let ((n (string->number s)))
        (if (fixnum? n) n default-val))
      default-val)))

(def (remove-eq x (xs : :list))
  => :list
  (let lp ((cur xs :- :list) (acc '() :- :list))
    => :list
    (if (null? cur)
      (reverse acc)
      (lp (cdr cur) (if (eq? (car cur) x) acc (cons (car cur) acc))))))

(def (shared-prefix-len (v1 : :vector) (v2 : :vector))
  => :fixnum
  (let ((lim (fxmin (vector-length v1) (vector-length v2))))
    (let lp ((i 0 :- :fixnum))
      => :fixnum
      (if (and (fx< i lim) (fx= (vector-ref v1 i) (vector-ref v2 i)))
        (lp (fx+ i 1))
        i))))

(def (take-recent-ids (rev-ids : :list) (n : :fixnum))
  => :list
  (let lp ((xs rev-ids :- :list) (k n :- :fixnum) (acc '() :- :list))
    => :list
    (if (or (null? xs) (fx<= k 0))
      acc
      (lp (cdr xs) (fx- k 1) (cons (car xs) acc)))))

;;; ADR-0021 (Quint Spec #29 & Lean Theorem 103): Path-rename-invariant model identity.
;;; Derives model identity strictly from explicit `KONTINUUM_MODEL_NAME` override or
;;; loaded container metadata (`kont_model_name(model)` -> GGUF `general.name` /
;;; HF `config.json` `_name_or_path` / structural `<Arch>-<L>L-<H>d`), never from
;;; directory or filename substring heuristics.
(def (resolve-model-identity model (override-name :? :string := #f))
  => :string
  (let ((env-name (or override-name (getenv "KONTINUUM_MODEL_NAME" #f))))
    (cond
     ((and (string? env-name) (fx> (string-length env-name) 0)) env-name)
     (model (:- (c-kont-model-name model) :string))
     (else "unknown-model"))))

;;; Fixed-slot Gerbil v0.19 typed session/spine entry pinned in Two-Tier HBM<->DRAM cache (ADR-0010 / ADR-0013 Stage 3A).
;;; `pf-state` & `off-state`: 0 = idle, 1 = SMP slice in flight, 2 = ready to commit, 3 = failed, 4 = slice-paused.
(defstruct pinned-session
  ((seq            :? :foreign)  ;; HBM kont_seq_t* when resident in HBM, #f when offloaded to DRAM
   (offload        :? :foreign)  ;; Host DRAM kont_offload_seq_t* when offloaded, #f when in HBM
   (pvec           :  :vector)
   (phash          :  :integer)
   (expire-ms      :  :integer)
   (producer-key   :  :string)
   (last-access-ms :- :integer)
   (block-count    :- :fixnum)
   (spine-hash     :  :integer)  ;; Shared C4 spine lineage hash (> 0) for Q2 group-coherent spill
   (pf-seq         :? :foreign)  ;; Disjoint reserved HBM kont_seq_t* during sliced/async restore
   (pf-state       :  AtomicFxBox)
   (pf-done        :? Completion)
   (pf-cursor      :- :fixnum)   ;; Next block index for sliced DRAM->HBM restore
   (pf-total       :- :fixnum)   ;; Total blocks for sliced DRAM->HBM restore
   (off-pending    :? :foreign)  ;; Staging kont_offload_seq_t* during sliced HBM->DRAM offload
   (off-state      :  AtomicFxBox)
   (off-done       :? Completion)
   (off-cursor     :- :fixnum)   ;; Next block index for sliced HBM->DRAM offload
   (off-total      :- :fixnum)   ;; Total blocks for sliced HBM->DRAM offload
   (off-is-session? :- :boolean)
   (gov            :  kv-scope))
  final: #t)

(def (make-hbm-pinned-session (seq : :foreign) (pvec : :vector) (phash : :integer)
                              (expire-ms : :integer) (producer-key : :string)
                              (now : :integer) (block-count : :fixnum)
                              (spine-hash : :integer := 0)
                              (gov : kv-scope := (default-kv-scope producer-key)))
  => pinned-session
  (make-pinned-session seq #f pvec phash expire-ms producer-key now block-count
                       spine-hash #f (make-atomic-fxbox 0) #f 0 0
                       #f (make-atomic-fxbox 0) #f 0 0 #f gov))

;;; ADR-0015 Request-Private Zero-Copy COW Multi-Choice Fan-Out Group (Quint #24 / Lean Thms 78-80).
(defstruct fanout-group
  ((n                   :  :fixnum)
   (plen                :  :fixnum)
   (leader-id           :  :string)
   (siblings            :- :list)      ;; follower gen-reqs (indices 1..n-1)
   (prefix-seq          :? :foreign)   ;; Zero-KV-copy COW `kont_seq_t*` snapshot (`O(prefix_blocks)` metadata)
   (shared-prompt-slabs :- :fixnum)
   (unforked-count      :- :fixnum)
   (fanned-out?         :- :boolean)
   (terminal-reason     :? :symbol)    ;; #f while running, else 'cancelled/'timeout/'oom
   (aborted?            :  AtomicFxBox)
   ;; Multiplexed parent mailbox: `(cons choice-index ev)` from all N choices (zero extra threads!).
   (mux-mu              :- :mutex)
   (mux-cv              :- :condvar)
   (mux-queue           :- :list))
  final: #t)

;;; Fixed-slot Gerbil v0.19 typed per-request state owned by the GPU scheduler.
(defstruct gen-req
  ((id               :  :string)
   (pvec             :  :vector)
   (plen             :  :fixnum)
   (phash            :  :integer)
   (producer-key     :  :string)
   (max-tokens       :  :fixnum)
   (ban-substr       :? :string)
   (stop-seqs        :  :list)
   (sampling         :? sampling-params)
   (logprob-entries  :- :list)
   (session-id       :? :string)
   (tool-ttl-ms      :? :fixnum)
   (deadline-ms      :? :integer)
   (enqueue-seq      :  :fixnum)
   (priority-boost   :  :fixnum)
   (stream?          :  :boolean)
   (contract         :? plan-contract)
   (cancelled?       :  AtomicFxBox)
   ;; Scheduler-owned mutable fields (touched only on scheduler thread once admitted):
   (seq              :? :foreign)
   (bitset           :? :foreign)
   (step-bitset      :? :foreign)
   (dfa              :? :foreign)
   (dfa-owned?       :- :boolean)
   (dfa-state        :- :fixnum)
   (ckpt-dfa-state   :- :fixnum)
   (repair-rules     :- :list)
   (prefill-pos      :- :fixnum)
   (decode-step      :- :fixnum)
   (last-tok         :- :fixnum)
   (gen-ids          :- :list)
   (ttl-hit?         :- :boolean)
   (ttl-cached       :- :fixnum)
   (dram-restored?   :- :boolean)
   (disk-restored?   :- :boolean)
   (dram-restore-ms  :- :flonum)
   ;; Cross-session hierarchical content-addressed C4 Prefix-Tree COW sharing (ADR-0008 Model 1):
   (spine-hash       :  :integer)
   (spine-tok-len    :  :fixnum)
   (prefix-entries   :  :list)
   (global-spine-hit? :- :boolean)
   ;; Structure-guided speculative COW tree & adaptive cutoff (w = window, k = continuation):
   (speculative-w    :  :fixnum)
   (spec-branches    :  :fixnum)
   (adaptive-cutoff  :  :fixnum)
   (verify-logits?   :  :boolean)
   (disable-sharing? :  :boolean)
   (spec-drafted     :- :fixnum)
   (spec-accepted    :- :fixnum)
   (spec-passes      :- :fixnum)
   (spec-tree-hits   :- :fixnum)
   (spec-throttled   :- :fixnum)
   (spec-ewma-milli  :- :fixnum)
   (spec-cooldown    :- :fixnum)
   (spec-miss-streak :- :fixnum)
   (spec-propose-us  :- :flonum)
   (spec-propose-calls :- :fixnum)
   (logits-chain     :- :integer)
   ;; Per-request execution timeline & stage breakdown (queue / prefill / decode / pin / verify / GPU):
   (t-enqueue-s      :  :flonum)
   (queue-wait-ms    :- :flonum)
   (cpu-sched-ms     :- :flonum)
   (sse-flush-ms     :- :flonum)
   (prefill-ms       :- :flonum)
   (decode-ms        :- :flonum)
   (pin-ms           :- :flonum)
   (spec-verify-ms   :- :flonum)
   (spec-rejects     :- :fixnum)
   (gpu-active-base  :- :flonum)
   (gpu-union-base   :- :flonum)
   (gpu-gap-base     :- :flonum)
   (gpu-cmds-base    :- :integer)
   ;; Clause-boundary SRFI-226 + Unified Checkpoint Protocol fields (verified plan repair):
   (ckpt             :? unified-checkpoint)
   (ckpt-saved?      :- :boolean)
   (ckpt-cut-policy  :- :symbol)
   (ckpt-step        :- :fixnum)
   (ckpt-pos         :- :fixnum)
   (ckpt-last-tok    :- :fixnum)
   (ckpt-gen-ids     :- :list)
   (rb-ckpt-step     :- :fixnum)
   (rb-ckpt-gen-ids  :- :list)
   (repairs-used     :- :fixnum)
   (violations       :- :list)
   (accepted?        :- :boolean)
   (in-repair?       :- :boolean)
   (repair-t0        :- :flonum)
   (check-ms         :- :flonum)
   (restore-ms       :- :flonum)
   (recompute-ms     :- :flonum)
   (release-ms       :- :flonum)
   (recompute-toks   :- :fixnum)
   (cow-copy-base    :- :integer)
   (cow-copy-delta   :- :integer)
   ;; Transactional SSE buffer & mid-flight selective fact-invalidation fields (P0):
   (sse-buf          :- :list)
   (sse-discarded    :- :fixnum)
   (fact-inv-flag    :  AtomicFxBox)
   (fact-inv-mu      :- :mutex)
   (fact-inv-payload :- :list)
   (fact-inv-count   :- :fixnum)
   ;; Thread-safe event mailbox from scheduler -> HTTP handler thread:
   (ev-mutex         :- :mutex)
   (ev-cv            :- :condvar)
   (ev-queue         :- :list)
   (ev-closed?       :- :boolean)
   ;; Physical 4-tuple KV isolation scope `(domain, principal, restriction_digest, producer_key)`
   (gov              :  kv-scope)
   (kv-admit-reason  :- :string)
   ;; ADR-0018 Multi-Choice (`n > 1`) COW Fan-Out binding:
   (choice-index     :- :fixnum)
   (fanout           :? fanout-group)
   (fanout-forked?   :- :boolean)
   ;; Distributed Tree COW Parent Session Lineage:
   (parent-session-id :? :string))
  final: #t)

;;; Fixed-slot Gerbil v0.19 typed Global Continuous-Batching Server State.
(defstruct server-state
  ((model-name       :  :string)
   (model            :  :foreign)
   (tok              :  :foreign)
   (digit-table      :  :vector)
   (arena            :  :foreign)
   (engine           :  :foreign)
   (bctx             :  :foreign)
   (bctx-pf          :  :foreign)
   (radix            :  radix-cache)
   (max-batch        :  :fixnum)
   (max-seq-len      :  :fixnum)
   (arena-blocks     :  :fixnum)
   (bytes-per-block  :  :fixnum)
   (tokens-per-block :  :fixnum)
   (prefill-chunk    :  :fixnum)
   (session-seqs     :~ hash-table?)
   (spine-seqs       :~ hash-table?)
   (facts            :  fact-store)
   (graph-kv         :  graph-kv-store)
   ;; P4 True-SMP Zero-Bubble Post-Step Vyukov Channel (Quint Spec #7 & Lean Thm 28):
   (post-chan        :- :object)
   ;; Pending request submission queue (HTTP threads -> scheduler thread;
   ;; BPE tokenization is 100% lock-free stateless across all SMP threads):
   (q-mutex          :- :mutex)
   (q-cv             :- :condvar)
   (pending-reqs     :- :list)
   (clear-sessions?  :  AtomicFxBox)
   (req-seq          :  AtomicFxBox)
   ;; Atomic telemetry counters:
   (active-reqs      :  AtomicFxBox)
   (queued-reqs      :  AtomicFxBox)
   (reqs-served      :  AtomicFxBox)
   (reqs-cancelled   :  AtomicFxBox)
   (reqs-timed-out   :  AtomicFxBox)
   (reqs-oom         :  AtomicFxBox)
   (toks-generated   :  AtomicFxBox)
   (ttl-hits         :  AtomicFxBox)
   (ttl-pins         :  AtomicFxBox)
   (global-spine-hits : AtomicFxBox)
   (spec-drafted-t   :  AtomicFxBox)
   (spec-accepted-t  :  AtomicFxBox)
   (spec-passes-t    :  AtomicFxBox)
   (spec-tree-hits-t :  AtomicFxBox)
   (spec-throttled-t :  AtomicFxBox)
   (bitset-guards    :  AtomicFxBox)
   (plan-repairs     :  AtomicFxBox)
   (sse-discarded-t  :  AtomicFxBox)
   ;; Bare-Pointer Linear Mode Custody (`KONTINUUM_LINEAR_MODE`):
   (linear-mode      :  :string)
   (linear-provider  :  :string)
   (linear-0ulp?     :  :boolean)
   (deterministic-gemm : :fixnum)
   ;; Hardware-Fence `wake_fd` -> Gambit `##wait-for-io!`,
   ;; Zero-Sleep Proactive COW Reclaim, & Native Gerbil Actor Telemetry:
   (pending-session-releases :- :list)
   (pending-release-waiters  :- :list)
   (sweep-needed?    :  AtomicFxBox)
   (wake-dev         :- :object)
   (wake-ofd         :- :fixnum)
   (engine-actor     :- :object)
   (io-wake-events   :  AtomicFxBox)
   (completion-fastpath-hits : AtomicFxBox)
   (zero-sleep-reclaims : AtomicFxBox)
   (actor-tree-runs  :  AtomicFxBox)
   (actor-branch-spawns : AtomicFxBox)
   (actor-rpc-calls  :  AtomicFxBox))
  final: #t)

;; Lock-free O(1) per-request & fanout event stream (`LFQueue` + Dekker SC wake).
;; Stored lazily as `(list %ev-stream)` inside `ev-queue` / `mux-queue` to preserve
;; `make-gen-req` / `make-fanout-group` ABI, zero `O(N^2)` `append`, zero mutex on
;; active streaming reads/writes, and automatic GC cleanup.
(defstruct %ev-stream (q closed-b sleep-b) final: #t)
(def %egress-enqueued  (make-atomic-fxbox 0))
(def %egress-wake-sent (make-atomic-fxbox 0))
(def %egress-wake-skip (make-atomic-fxbox 0))

(def (req-egress-stats)
  `((events_enqueued . ,(atomic-fxbox-ref %egress-enqueued (memory-order acquire)))
    (wake_signals . ,(atomic-fxbox-ref %egress-wake-sent (memory-order acquire)))
    (wake_skipped_active . ,(atomic-fxbox-ref %egress-wake-skip (memory-order acquire)))))

(def (%new-ev-stream) => %ev-stream
  (make-%ev-stream (new-lf-queue) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (%ensure-req-ev-stream! (r : gen-req)) => %ev-stream
  (let ((q r.ev-queue))
    (if (and (pair? q) (%ev-stream? (car q)))
      (:- (car q) %ev-stream)
      (begin
        (mutex-lock! r.ev-mutex)
        (let* ((q2 r.ev-queue)
               (st (if (and (pair? q2) (%ev-stream? (car q2)))
                     (:- (car q2) %ev-stream)
                     (let ((fresh (%new-ev-stream))) (set! r.ev-queue (list fresh)) fresh))))
          (mutex-unlock! r.ev-mutex)
          st)))))

(def (%ensure-fanout-ev-stream! (g : fanout-group)) => %ev-stream
  (let ((q g.mux-queue))
    (if (and (pair? q) (%ev-stream? (car q)))
      (:- (car q) %ev-stream)
      (begin
        (mutex-lock! g.mux-mu)
        (let* ((q2 g.mux-queue)
               (st (if (and (pair? q2) (%ev-stream? (car q2)))
                     (:- (car q2) %ev-stream)
                     (let ((fresh (%new-ev-stream))) (set! g.mux-queue (list fresh)) fresh))))
          (mutex-unlock! g.mux-mu)
          st)))))

(def (%ev-stream-push! (st : %ev-stream) (mu : :mutex) (cv : :condvar) item (close? : :boolean)) => :void
  (lfq-enqueue! st.q item)
  (when close? (atomic-fxbox-set! st.closed-b 1 (memory-order sequentially-consistent)))
  (atomic-fxbox-fetch-add! %egress-enqueued 1 (memory-order sequentially-consistent))
  (if (fx= (atomic-fxbox-ref st.sleep-b (memory-order sequentially-consistent)) 1)
    (begin (atomic-fxbox-fetch-add! %egress-wake-sent 1 (memory-order relaxed))
           (mutex-lock! mu) (condition-variable-broadcast! cv) (mutex-unlock! mu))
    (atomic-fxbox-fetch-add! %egress-wake-skip 1 (memory-order relaxed))))

(def (fanout-push-event! (fg : fanout-group) (choice-idx : :fixnum) (ev : :pair)) => :void
  (using (g fg :- fanout-group)
    (%ev-stream-push! (%ensure-fanout-ev-stream! g) g.mux-mu g.mux-cv (cons choice-idx ev) #f)))

(def (fanout-pop-event-timeout! (fg : fanout-group) (timeout-s : :flonum)) => :pair
  (using (g fg :- fanout-group)
    (using (st (%ensure-fanout-ev-stream! g) :- %ev-stream)
      (let-values (((ok? item) (lfq-try-dequeue! st.q)))
        (if ok? (:- item :pair)
          (begin
            (mutex-lock! g.mux-mu)
            (atomic-fxbox-set! st.sleep-b 1 (memory-order sequentially-consistent))
            (let-values (((ok2? it2) (lfq-try-dequeue! st.q)))
              (if ok2?
                (begin (atomic-fxbox-set! st.sleep-b 0 (memory-order sequentially-consistent))
                       (mutex-unlock! g.mux-mu) (:- it2 :pair))
                (begin (mutex-unlock! g.mux-mu g.mux-cv timeout-s)
                       (atomic-fxbox-set! st.sleep-b 0 (memory-order sequentially-consistent))
                       (let-values (((ok3? it3) (lfq-try-dequeue! st.q)))
                         (if ok3? (:- it3 :pair) (cons -1 (cons 'timeout #f)))))))))))))

(def (req-push-event! (req : gen-req) (ev : :pair)) => :void
  (using (r req :- gen-req)
    (let ((fg r.fanout))
      (if fg
        (fanout-push-event! fg r.choice-index ev)
        (let ((done? (eq? (car ev) 'done)))
          (when done? (set! r.ev-closed? #t))
          (%ev-stream-push! (%ensure-req-ev-stream! r) r.ev-mutex r.ev-cv ev done?))))))

(def (%ev-closed-drain (st : %ev-stream)) => (Maybe :pair)
  (let-values (((ok? ev) (lfq-try-dequeue! st.q)))
    (if ok? (:- ev :pair) #f)))

(def (req-pop-event! (req : gen-req)) => (Maybe :pair)
  (using (r req :- gen-req)
    (using (st (%ensure-req-ev-stream! r) :- %ev-stream)
      (let loop () => (Maybe :pair)
        (let-values (((ok? ev) (lfq-try-dequeue! st.q)))
          (cond
           (ok? (:- ev :pair))
           ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 1)
            (%ev-closed-drain st))
           (else
            (mutex-lock! r.ev-mutex)
            (atomic-fxbox-set! st.sleep-b 1 (memory-order sequentially-consistent))
            (let-values (((ok2? ev2) (lfq-try-dequeue! st.q)))
              (cond
               (ok2? (atomic-fxbox-set! st.sleep-b 0 (memory-order sequentially-consistent))
                     (mutex-unlock! r.ev-mutex) (:- ev2 :pair))
               ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 1)
                (atomic-fxbox-set! st.sleep-b 0 (memory-order sequentially-consistent))
                (mutex-unlock! r.ev-mutex) (%ev-closed-drain st))
               (else (mutex-unlock! r.ev-mutex r.ev-cv)
                     (atomic-fxbox-set! st.sleep-b 0 (memory-order sequentially-consistent))
                     (loop)))))))))))

(def (req-pop-event-timeout! (req : gen-req) (timeout-s : :flonum)) => (Maybe :pair)
  (using (r req :- gen-req)
    (using (st (%ensure-req-ev-stream! r) :- %ev-stream)
      (let-values (((ok? ev) (lfq-try-dequeue! st.q)))
        (cond
         (ok? (:- ev :pair))
         ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 1)
          (%ev-closed-drain st))
         (else
          (mutex-lock! r.ev-mutex)
          (atomic-fxbox-set! st.sleep-b 1 (memory-order sequentially-consistent))
          (let-values (((ok2? ev2) (lfq-try-dequeue! st.q)))
            (cond
             (ok2? (atomic-fxbox-set! st.sleep-b 0 (memory-order sequentially-consistent))
                   (mutex-unlock! r.ev-mutex) (:- ev2 :pair))
             ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 1)
              (atomic-fxbox-set! st.sleep-b 0 (memory-order sequentially-consistent))
              (mutex-unlock! r.ev-mutex) (%ev-closed-drain st))
             (else
              (mutex-unlock! r.ev-mutex r.ev-cv timeout-s)
              (atomic-fxbox-set! st.sleep-b 0 (memory-order sequentially-consistent))
              (let-values (((ok3? ev3) (lfq-try-dequeue! st.q)))
                (cond
                 (ok3? (:- ev3 :pair))
                 ((fx= (atomic-fxbox-ref st.closed-b (memory-order sequentially-consistent)) 1) #f)
                 (else (cons 'timeout #f)))))))))))))

(def (req-cancel! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (atomic-fxbox-set! r.cancelled? 1 (memory-order release))))

(def (req-cancelled-now? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (fx> (atomic-fxbox-ref r.cancelled? (memory-order acquire)) 0)))

(def (req-needs-host-sampler? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (sampling-params-needs-host-sampler? r.sampling)))

(def %server-shutting-down (make-atomic-fxbox 0))

(def (server-shutting-down?)
  => :boolean
  (fx> (atomic-fxbox-ref %server-shutting-down (memory-order acquire)) 0))

(def (reset-server-shutdown!)
  => :void
  (atomic-fxbox-set! %server-shutting-down 0 (memory-order release))
  (void))

(def (request-server-shutdown! (st : server-state))
  => :void
  (using (s st :- server-state)
    (when (fx= (atomic-fxbox-swap! %server-shutting-down 1 (memory-order acquire-release)) 0)
      (mutex-lock! s.q-mutex)
      (condition-variable-broadcast! s.q-cv)
      (mutex-unlock! s.q-mutex))))

;; Wait-free per-`server-state` lock-free two-queue ingress (`REQ-ANIP-1`).
;; Eliminates per-request `s.q-mutex` contention & `O(N)` `append` in `enqueue-request!`
;; while keeping `make-server-state` slot ABI 100% unchanged across all call sites.
(defstruct %server-ingress
  ((merger    : two-queue-merger)
   sleeping?
   wake-sent
   wake-skipped)
  final: #t)

(def %server-ingress-ct (new-eq-concurrent-table 32))

(def (%get-server-ingress (st : server-state)) => %server-ingress
  (:- (eq-ct-get-or-create!
        %server-ingress-ct st
        (lambda ()
          (make-%server-ingress (new-two-queue-merger)
                                (make-fx-counter 0)
                                (make-fx-counter 0)
                                (make-fx-counter 0))))
      %server-ingress))

(def (server-ingress-set-sleeping! (st : server-state) (sleeping? : :boolean)) => :void
  (let ((ig (%get-server-ingress st)))
    (fx-counter-set-sc! (%server-ingress-sleeping? ig) (if sleeping? 1 0)))
  (void))

(def (server-ingress-sleeping? (st : server-state)) => :boolean
  (let ((raw (eq-ct-ref %server-ingress-ct st)))
    (and (%server-ingress? raw)
         (fx= (fx-counter-ref-sc (%server-ingress-sleeping? (:- raw %server-ingress))) 1))))

(def (server-ingress-pending? (st : server-state)) => :boolean
  (let ((raw (eq-ct-ref %server-ingress-ct st)))
    (and (%server-ingress? raw)
         (not (two-queue-empty? (%server-ingress-merger (:- raw %server-ingress)))))))

;; Single-owner batch drain called by `scheduler-loop!` under `s.q-mutex`.
;; Moves all currently enqueued lock-free `LFQueue` items into `s.pending-reqs` in O(B).
(def (drain-server-ingress! (st : server-state) (max-items : :fixnum := 0)) => :fixnum
  (let ((raw (eq-ct-ref %server-ingress-ct st)))
    (if (not (%server-ingress? raw))
      0
      (let ((batch (two-queue-drain-batch!
                     (%server-ingress-merger (:- raw %server-ingress))
                     max-items)))
        (if (null? batch)
          0
          (using (s st :- server-state)
            (set! s.pending-reqs
                  (if (null? s.pending-reqs)
                    batch
                    (append s.pending-reqs batch)))
            (length batch)))))))

(def (server-ingress-stats (st : server-state))
  (let ((raw (eq-ct-ref %server-ingress-ct st)))
    (if (not (%server-ingress? raw))
      '()
      (using (ig (:- raw %server-ingress) :- %server-ingress)
        (append (two-queue-stats ig.merger)
                `((wake_signals . ,(fx-counter-ref ig.wake-sent))
                  (wake_skipped_active . ,(fx-counter-ref ig.wake-skipped))))))))

(def (enqueue-request! (st : server-state) (req : gen-req) (lane : :symbol := 'peer))
  => :void
  (using (s st :- server-state)
    (let ((ig (%get-server-ingress st)))
      (two-queue-enqueue! (%server-ingress-merger ig) lane req)
      (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order sequentially-consistent))
      (if (fx= (fx-counter-ref-sc (%server-ingress-sleeping? ig)) 1)
        (begin
          (fx-counter-add! (%server-ingress-wake-sent ig) 1)
          (mutex-lock! s.q-mutex)
          (condition-variable-signal! s.q-cv)
          (mutex-unlock! s.q-mutex))
        (fx-counter-add! (%server-ingress-wake-skipped ig) 1)))))

(def (reclaim-req-resources! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (when r.step-bitset
      (c-kont-bitset-destroy r.step-bitset)
      (set! r.step-bitset #f))
    (when (and r.dfa r.dfa-owned?)
      (c-kont-dfa-destroy r.dfa))
    (set! r.dfa #f)
    (set! r.dfa-owned? #f)
    (when r.bitset
      (c-kont-bitset-destroy r.bitset)
      (set! r.bitset #f))
    (when r.ckpt
      (release-unified-checkpoint! r.ckpt)
      (set! r.ckpt #f))
    (when r.seq
      (c-kont-seq-release-all r.seq)
      (set! r.seq #f))))

(def (flush-sse-buf! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (when (and r.stream? (pair? r.sse-buf))
      (let ((chunk (:- (apply string-append (reverse r.sse-buf)) :string)))
        (set! r.sse-buf '())
        (when (fx> (string-length chunk) 0)
          (req-push-event! r (cons 'token chunk)))))))

(def (discard-sse-buf! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (pair? r.sse-buf)
      (let ((n (length r.sse-buf)))
        (set! r.sse-discarded (fx+ r.sse-discarded n))
        (set! r.sse-buf '())
        (atomic-fxbox-fetch-add! s.sse-discarded-t n (memory-order relaxed))))))

(def (req-consume-fact-invalidation! (req : gen-req))
  => (Maybe :list)
  (using (r req :- gen-req)
    (if (fx= (atomic-fxbox-ref r.fact-inv-flag (memory-order acquire)) 0)
      #f
      (begin
        (mutex-lock! r.fact-inv-mu)
        (let ((payload r.fact-inv-payload))
          (set! r.fact-inv-payload '())
          (atomic-fxbox-set! r.fact-inv-flag 0 (memory-order release))
          (mutex-unlock! r.fact-inv-mu)
          (if (pair? payload) payload #f))))))

(def (bind-req-fact-dep! (st : server-state) (req : gen-req) (fid : :string))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((max-b (and r.contract (plan-contract-max-budget r.contract))))
      (fact-store-bind-req-dep!
        s.facts r.id fid max-b
        (lambda ((canon-fid :- :string) _ver (valid? :- :boolean) _price (live-qs :- :list))
          (mutex-lock! r.fact-inv-mu)
          (set! r.fact-inv-payload
                `((rule . ,(if (not valid?) "live_fact_invalidated" "live_fact_budget_exceeded"))
                  (offending . ,canon-fid)
                  (bans . ,(list canon-fid))
                  (valid-quotes . ,live-qs)))
          (atomic-fxbox-set! r.fact-inv-flag 1 (memory-order release))
          (mutex-unlock! r.fact-inv-mu)))
      (void))))

(def (bind-contract-watch-facts! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when r.contract
      (for-each
        (lambda ((fid :- :string))
          (let ((fe (fact-store-get s.facts fid)))
            (when (or (not fe) (fact-entry-valid? fe))
              (bind-req-fact-dep! s r fid))))
        (plan-contract-watch-facts r.contract)))))

