;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.SchedulerPlane
;;; Feature:   ServeRecordDefs
;;;
;;; ABI-preserving typed serving record layouts (`pinned-session`,
;;; `fanout-group`, `gen-req`, `server-state`) and pure helper utilities
;;; split from `server/scheduler-plane/serve-types-records.ss`.
;;; Pure-Scheme, ZERO mutexes, ZERO global mutable state, ZERO `Any`/`:t`.

(import :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .o)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-env-get)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/types
                 register-subblock-serving-record-lens!)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol)

(export (struct-out pinned-session)
        (struct-out fanout-group)
        (struct-out gen-req)
        (struct-out server-state)
        env-int
        remove-eq
        shared-prefix-len
        take-recent-ids
        resolve-model-identity
        make-hbm-pinned-session
        req-needs-host-sampler?)

(def (env-int (name : :string) (default-val : :fixnum))
  => :fixnum
  (let ((s (host-env-get name #f)))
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

;;; Path-rename-invariant model identity derived strictly from explicit
;;; `KONTINUUM_MODEL_NAME` override or loaded container metadata
;;; (`c-kont-model-name`), never from directory or filename heuristics.
(def (resolve-model-identity model (override-name :? :string := #f))
  => :string
  (let ((env-name (or override-name (host-env-get "KONTINUUM_MODEL_NAME" #f))))
    (cond
     ((and (string? env-name) (fx> (string-length env-name) 0)) env-name)
     (model (:- (c-kont-model-name model) :string))
     (else "unknown-model"))))

;;; Fixed-slot typed session/spine entry pinned in two-tier HBM<->DRAM cache.
;;; `pf-state` & `off-state`: 0 = idle, 1 = Actor slice in flight,
;;; 2 = ready to commit, 3 = failed, 4 = slice-paused.
(defstruct pinned-session
  (seq                           ;; HBM sequence handle when resident, #f when offloaded
   offload                       ;; Host DRAM offload handle when offloaded, #f in HBM
   (pvec           :  :vector)
   (phash          :  :integer)
   (expire-ms      :  :integer)
   (producer-key   :  :string)
   (last-access-ms :- :integer)
   (block-count    :- :fixnum)
   (spine-hash     :  :integer)  ;; Shared spine lineage hash (> 0) for coherent spill
   pf-seq                        ;; Disjoint reserved HBM sequence during async restore
   (pf-state       :  AtomicFxBox)
   (pf-done        :? Completion)
   (pf-cursor      :- :fixnum)   ;; Next block index for sliced DRAM->HBM restore
   (pf-total       :- :fixnum)   ;; Total blocks for sliced DRAM->HBM restore
   off-pending                   ;; Staging DRAM offload handle during sliced offload
   (off-state      :  AtomicFxBox)
   (off-done       :? Completion)
   (off-cursor     :- :fixnum)   ;; Next block index for sliced HBM->DRAM offload
   (off-total      :- :fixnum)   ;; Total blocks for sliced HBM->DRAM offload
   (off-is-session? :- :boolean)
   (gov            :  kv-scope))
  final: #t)

(def (make-hbm-pinned-session seq (pvec : :vector) (phash : :integer)
                              (expire-ms : :integer) (producer-key : :string)
                              (now : :integer) (block-count : :fixnum)
                              (spine-hash : :integer := 0)
                              (gov : kv-scope := (default-kv-scope producer-key)))
  => pinned-session
  (make-pinned-session seq #f pvec phash expire-ms producer-key now block-count
                       spine-hash #f (make-atomic-fxbox 0) #f 0 0
                       #f (make-atomic-fxbox 0) #f 0 0 #f gov))

;;; Request-private zero-copy COW multi-choice fan-out group.
(defstruct fanout-group
  ((n                   :  :fixnum)
   (plen                :  :fixnum)
   (leader-id           :  :string)
   (siblings            :- :list)      ;; follower gen-reqs (indices 1..n-1)
   prefix-seq                          ;; Zero-KV-copy COW `emmu-seq` snapshot
   (shared-prompt-slabs :- :fixnum)
   (unforked-count      :- :fixnum)
   (fanned-out?         :- :boolean)
   (terminal-reason     :? :symbol)    ;; #f while running, else 'cancelled/'timeout/'oom
   (aborted?            :  AtomicFxBox)
   ;; Multiplexed parent mailbox: `(cons choice-index ev)` from all N choices (lock-free CAS).
   (mux-mu              :- :object)
   (mux-cv              :- :object)
   (mux-queue           :- :list))
  final: #t)

;;; Fixed-slot typed per-request state owned by the GPU scheduler.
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
   ;; Scheduler-owned mutable fields (touched only by owning scheduler actor):
   seq
   bitset
   step-bitset
   dfa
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
   ;; Cross-session hierarchical content-addressed prefix-tree COW sharing:
   (spine-hash       :  :integer)
   (spine-tok-len    :  :fixnum)
   (prefix-entries   :  :list)
   (global-spine-hit? :- :boolean)
   ;; Structure-guided speculative COW tree & adaptive cutoff:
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
   ;; Per-request execution timeline & stage breakdown:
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
   ;; Clause-boundary SRFI-226 + Unified Checkpoint Protocol fields:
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
   ;; Transactional SSE buffer & mid-flight selective fact-invalidation fields:
   (sse-buf          :- :list)
   (sse-discarded    :- :fixnum)
   (fact-inv-flag    :  AtomicFxBox)
   (fact-inv-mu      :- :object)
   (fact-inv-payload :- :list)
   (fact-inv-count   :- :fixnum)
   ;; Lock-free event mailbox from scheduler -> HTTP handler actor:
   (ev-mutex         :- :object)
   (ev-cv            :- :object)
   (ev-queue         :- :list)
   (ev-closed?       :- :boolean)
   ;; Physical 4-tuple KV isolation scope:
   (gov              :  kv-scope)
   (kv-admit-reason  :- :string)
   ;; Multi-choice COW fan-out binding:
   (choice-index     :- :fixnum)
   (fanout           :? fanout-group)
   (fanout-forked?   :- :boolean)
   ;; Distributed tree COW parent session lineage:
   (parent-session-id :? :string)
   ;; Two-phase `<think>` budget & body-DFA channel isolation:
   (enable-thinking?        :  :boolean)
   (thinking-budget         :  :fixnum)
   (in-thinking?            :- :boolean)
   (thinking-tokens-used    :- :fixnum)
   (thinking-budget-forced? :- :boolean)
   (think-close-ids         :  :vector)
   (think-close-idx         :- :fixnum)
   (think-force-bs          :- :t))
  final: #t)

;;; Fixed-slot typed global continuous-batching server state.
(defstruct server-state
  ((model-name       :  :string)
   model
   tok
   (digit-table      :  :vector)
   arena
   engine
   bctx
   bctx-pf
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
   ;; Post-step lock-free channel:
   (post-chan        :- :object)
   ;; Pending request submission queue:
   (q-mutex          :- :t)
   (q-cv             :- :object)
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
   ;; Bare-pointer linear mode custody (`KONTINUUM_LINEAR_MODE`):
   (linear-mode      :  :string)
   (linear-provider  :  :string)
   (linear-0ulp?     :  :boolean)
   (deterministic-gemm : :fixnum)
   ;; Hardware-fence wake handle, proactive COW reclaim & native Actor telemetry:
   (pending-session-releases :- :list)
   (pending-release-waiters  :- :list)
   (sweep-needed?    :  AtomicFxBox)
   (wake-dev         :- :object)
   (wake-ofd         :- :fixnum)
   (engine-actor     :- :object)
   (io-wake-events   :  AtomicFxBox)
   (completion-direct-hits : AtomicFxBox)
   (zero-sleep-reclaims : AtomicFxBox)
   (actor-tree-runs  :  AtomicFxBox)
   (actor-branch-spawns : AtomicFxBox)
   (actor-rpc-calls  :  AtomicFxBox))
  final: #t)

(def (req-needs-host-sampler? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (sampling-params-needs-host-sampler? r.sampling)))

(register-subblock-serving-record-lens!
  (.o st-model:             (lambda ((s : server-state)) (using (st s :- server-state) st.model))
      st-arena:             (lambda ((s : server-state)) (using (st s :- server-state) st.arena))
      st-tpb:               (lambda ((s : server-state)) (using (st s :- server-state) st.tokens-per-block))
      st-det-gemm:          (lambda ((s : server-state)) (using (st s :- server-state) st.deterministic-gemm))
      req-gov:              (lambda ((r : gen-req)) (using (rq r :- gen-req) rq.gov))
      req-producer-key:     (lambda ((r : gen-req)) (using (rq r :- gen-req) rq.producer-key))
      req-phash:            (lambda ((r : gen-req)) (using (rq r :- gen-req) rq.phash))
      req-plen:             (lambda ((r : gen-req)) (using (rq r :- gen-req) rq.plen))
      req-pvec:             (lambda ((r : gen-req)) (using (rq r :- gen-req) rq.pvec))
      req-seq:              (lambda ((r : gen-req)) (using (rq r :- gen-req) rq.seq))
      req-prefill-pos:      (lambda ((r : gen-req)) (using (rq r :- gen-req) rq.prefill-pos))
      req-max-tokens:       (lambda ((r : gen-req)) (using (rq r :- gen-req) rq.max-tokens))
      req-disable-sharing?: (lambda ((r : gen-req)) (using (rq r :- gen-req) rq.disable-sharing?))
      req-eligible?:
        (lambda ((r : gen-req))
          (using (rq r :- gen-req)
            (and (not rq.disable-sharing?)
                 (not rq.contract)
                 (not rq.dfa)
                 (not rq.bitset)
                 (not (req-needs-host-sampler? rq))
                 (null? rq.stop-seqs)
                 (not rq.verify-logits?)
                 (fx>= rq.plen 2))))))
