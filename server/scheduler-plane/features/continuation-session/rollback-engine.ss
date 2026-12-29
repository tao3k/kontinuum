;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; SRFI-226 Transactional Plan Rollback, Clause Checkpointing, Bitset Repair
;;; Guard Compilation, Radix-TTL Pinning, and Request Finalization Engine
;;; (`server/scheduler-plane/features/continuation-session/rollback-engine.ss`).
;;; Extracted from `bin/kontinuum-serve.ss` (ADR-0013 Stage 1C).
;;; Strictly ZERO `Any` / `:t` types.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/server/wire/http-json
        (only-in :tao3k/kontinuum/server/wire/features/token-codec/objects decode-token-list)
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/prefill-coalescer
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/ssm-cot-clean-checkpoint
        :tao3k/kontinuum/server/wire/spec-prefix-admission
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/cot-virtual-prefix-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/multi-choice
        :tao3k/kontinuum/runtime/residency/features/online-cut-policy/policy
        :tao3k/kontinuum/runtime/emmu-kv/fabric-residency-governor
        :tao3k/kontinuum/kernel/tile-schedule/online-solver
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export finish-req!
        maybe-pin-radix-ttl!
        save-clause-checkpoint!
        effective-step-bitset!
        apply-repair-constraints!
        validate-clause-full!
        trigger-plan-rollback!
        rollback-pin-pressure-suppressions
        rollback-replay-pressure-denials)

(def *rb-pin-pressure-suppressions* (make-atomic-fxbox 0))
(def *rb-replay-pressure-denials*   (make-atomic-fxbox 0))

(def (rollback-pin-pressure-suppressions) => :fixnum
  (atomic-fxbox-ref *rb-pin-pressure-suppressions* (memory-order acquire)))

(def (rollback-replay-pressure-denials) => :fixnum
  (atomic-fxbox-ref *rb-replay-pressure-denials* (memory-order acquire)))

;; Compile-time specialized `'serve-rollback` effect (zero-capture tail-resumptive).

(def (finish-req! (st : server-state) (req : gen-req) (reason : :symbol))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (fact-store-unbind-req! s.facts r.id)
    (kv-disk-await-req-persists! r.id)
    (kv-disk-discard-prefetched-prefix! r.id)
    (server-credit-release-req! s r.id)
    (cleanup-req-mode-state! r.id)
    (release-single-flight-req! r)
    (fanout-on-req-finish! s r reason finish-req!)
    (when r.in-repair?
      (set! r.recompute-ms (+ r.recompute-ms (* (- (now-s) r.repair-t0) 1000.0)))
      (set! r.in-repair? #f))
    (when (and r.contract (fx> r.repairs-used 0))
      (set! r.cow-copy-delta
            (max 0 (- (emmu-arena-cow-copy-blocks s.arena) r.cow-copy-base))))
    (when (and r.stream? r.contract (pair? r.sse-buf))
      (if (and r.accepted? (not (memq reason '(cancelled timeout oom))))
        (flush-sse-buf! r)
        (discard-sse-buf! s r)))
    (let* ((ordered (reverse r.gen-ids))
           (n-gen (length ordered))
           (text (if r.stream?
                   ""
                   (trim-at-stop-sequences (decode-token-list s.tok ordered) r.stop-seqs)))
           (dfa-meta (req-dfa-meta-alist r))
           (t-rel0 (now-s))
           (orig-seq r.seq)
           (ssm-clean-replayed? #f))
      ;; Turn-Boundary CoT KV Pinning (`CP-1` + `SSM-CoT-1`): MUST run BEFORE
      ;; `reclaim-req-resources!` releases `r.seq`! Pins the completed Turn-N COW
      ;; sequence with Turn N's `<think>` span archived/retracted (GQA/MLA) OR
      ;; compacted via pre-`<think>` O(1) SSM clean-state snapshot + Body-only
      ;; replay (Hybrid decoupled-SSM) so Turn N+1 hits 100% prefix with 0-ULP
      ;; zero `<think>` bleed/taint!
      (let ((ssm-snap (consume-req-ssm-pre-think-snapshot! r.id)))
        (when (and (not r.disable-sharing?) r.session-id r.seq
                   (req-thinking-governance-turn-boundary-active? r.id))
          (let* ((now-tb (now-ms))
                 (ttl-tb (if (and r.tool-ttl-ms (fx> r.tool-ttl-ms 0)) r.tool-ttl-ms 60000))
                 (decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1)))
            (if (and decoupled-ssm? (not r.in-thinking?) (ssm-cot-pre-think-snapshot? ssm-snap))
              (let* ((body-toks (let drop ((xs ordered) (k r.thinking-tokens-used))
                                  (if (or (null? xs) (fx<= k 0)) xs (drop (cdr xs) (fx- k 1))))))
                (let-values (((clean-seq clean-pvec replayed-n)
                              (ssm-cot-build-clean-turn-boundary-seq!
                                s.model r.seq r.pvec body-toks ssm-snap)))
                  (when (and clean-seq (vector? clean-pvec))
                    (let ((old (hash-get s.session-seqs r.session-id)))
                      (when old
                        (when (pinned-session-seq old)
                          (detach-seq-block-isolated-layout! (pinned-session-seq old)))
                        (release-pinned-entry! s old #t)))
                    (let ((bid (emmu-seq-block-at clean-seq 0)))
                      (when (fx>= bid 0)
                        (radix-insert! s.radix r.phash bid now-tb)
                        (radix-pin-ttl! s.radix r.phash now-tb ttl-tb)))
                    (record-ssm-cot-clean-replay! replayed-n)
                    (set! ssm-clean-replayed? #t)
                    (hash-put! s.session-seqs r.session-id
                               (make-hbm-pinned-session clean-seq clean-pvec r.phash
                                                        (+ now-tb ttl-tb) r.producer-key now-tb
                                                        (emmu-seq-block-count clean-seq)
                                                        r.spine-hash r.gov)))))
              (let* ((full-toks (list->vector (append (vector->list r.pvec) ordered)))
                     (forked-tb (emmu-seq-fork r.seq)))
                (when forked-tb
                  (let ((old (hash-get s.session-seqs r.session-id)))
                    (when old
                      (when (pinned-session-seq old)
                        (detach-seq-block-isolated-layout! (pinned-session-seq old)))
                      (release-pinned-entry! s old #t)))
                  (let ((bid (emmu-seq-block-at forked-tb 0)))
                    (when (fx>= bid 0)
                      (radix-insert! s.radix r.phash bid now-tb)
                      (radix-pin-ttl! s.radix r.phash now-tb ttl-tb)))
                  (req-thinking-governance-prepare-session-pin! r.id forked-tb)
                  (hash-put! s.session-seqs r.session-id
                             (make-hbm-pinned-session forked-tb full-toks r.phash
                                                      (+ now-tb ttl-tb) r.producer-key now-tb
                                                      (emmu-seq-block-count forked-tb)
                                                      r.spine-hash r.gov))))))))
      (let ((receipt-obj
             (and r.contract
                  (let* ((used-rb? (fx> r.repairs-used 0))
                         (rep-step (if used-rb? r.rb-ckpt-step r.ckpt-step))
                         (prefix-ids (reverse (if used-rb? r.rb-ckpt-gen-ids r.ckpt-gen-ids)))
                         (k (length prefix-ids))
                         (suffix-ids (let drop ((xs ordered :- :list) (i 0 :- :fixnum))
                                       => :list
                                       (if (or (null? xs) (fx>= i k)) xs (drop (cdr xs) (fx+ i 1)))))
                         (prefix-str (decode-token-list s.tok prefix-ids))
                         (suffix-str (decode-token-list s.tok suffix-ids)))
                    (reclaim-req-resources! r)
                    (set! r.release-ms (+ r.release-ms (* (- (now-s) t-rel0) 1000.0)))
                    (build-repair-receipt-obj
                      `((accepted? . ,r.accepted?)
                        (repairs . ,r.repairs-used)
                        (ckpt-step . ,rep-step)
                        (prefix-preserved . ,prefix-str)
                        (repaired-suffix . ,suffix-str)
                        (violations . ,(reverse r.violations))
                        (plen . ,r.plen)
                        (n-gen . ,n-gen)
                        (recompute-toks . ,r.recompute-toks)
                        (cow-copy-blocks . ,r.cow-copy-delta)
                        (check-ms . ,r.check-ms)
                        (restore-ms . ,r.restore-ms)
                        (recompute-ms . ,r.recompute-ms)
                        (release-ms . ,r.release-ms)
                        (sse-transactional . ,r.stream?)
                        (sse-discarded-tokens . ,r.sse-discarded)
                        (fact-invalidations . ,r.fact-inv-count)
                        (external-writes-preserved . ,(fact-store-write-count s.facts))
                        (cut-policy . ,r.ckpt-cut-policy)))))))
        (unless r.contract
          (reclaim-req-resources! r))
        (publish-req-trajectory! r ordered reason)
        (cond
         ((eq? reason 'cancelled)
          (atomic-fxbox-fetch-add! s.reqs-cancelled 1 (memory-order relaxed)))
         ((eq? reason 'timeout)
          (atomic-fxbox-fetch-add! s.reqs-timed-out 1 (memory-order relaxed)))
         ((eq? reason 'oom)
          (atomic-fxbox-fetch-add! s.reqs-oom 1 (memory-order relaxed)))
         (else
          (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))))
        (atomic-fxbox-fetch-add! s.toks-generated n-gen (memory-order relaxed))
        (let* ((gpu-act (max 0.0 (- (c-kont-engine-gpu-active-ms-total s.engine) r.gpu-active-base)))
               (gpu-uni (max 0.0 (- (c-kont-engine-gpu-union-active-ms-total s.engine) r.gpu-union-base)))
               (gpu-gap (max 0.0 (- (c-kont-engine-gpu-gap-ms-total s.engine) r.gpu-gap-base)))
               (gpu-cmds (max 0 (- (c-kont-engine-gpu-cmd-count s.engine) r.gpu-cmds-base)))
               (peak-slabs (emmu-arena-peak-live-blocks s.arena)))
          (let ((think-gov-meta (req-thinking-governance-receipt-alist r.id))
                (vpa-meta (spec-vpa-take-req-meta-alist! r.id)))
            (detach-req-thinking-governance! r.id orig-seq)
            (fanout-post-emit-done! s r
              (append
                dfa-meta
                think-gov-meta
                vpa-meta
                `((ssm-cot-clean-replayed? . ,ssm-clean-replayed?))
              `((req-id . ,r.id)
                (reason . ,reason)
                (text . ,text)
                (logprob-entries . ,(reverse r.logprob-entries))
                (plen . ,r.plen)
                (n-gen . ,n-gen)
                (ttl-hit? . ,r.ttl-hit?)
                (ttl-cached . ,r.ttl-cached)
                (dram-restored? . ,r.dram-restored?)
                (disk-restored? . ,r.disk-restored?)
                (dram-restore-ms . ,r.dram-restore-ms)
                (global-spine-hit? . ,r.global-spine-hit?)
                (producer-key . ,r.producer-key)
                (spec-w . ,r.speculative-w)
                (spec-branches . ,r.spec-branches)
                (adaptive-cutoff . ,r.adaptive-cutoff)
                (spec-drafted . ,r.spec-drafted)
                (spec-accepted . ,r.spec-accepted)
                (spec-rejects . ,r.spec-rejects)
                (spec-passes . ,r.spec-passes)
                (spec-tree-hits . ,r.spec-tree-hits)
                (spec-throttled . ,r.spec-throttled)
                (spec-propose-us . ,r.spec-propose-us)
                (spec-propose-calls . ,r.spec-propose-calls)
                (verify-logits? . ,r.verify-logits?)
                (logits-chain . ,r.logits-chain)
                (queue-wait-ms . ,r.queue-wait-ms)
                (prefill-ms . ,r.prefill-ms)
                (decode-ms . ,r.decode-ms)
                (pin-ms . ,r.pin-ms)
                (spec-verify-ms . ,r.spec-verify-ms)
                (gpu-active-ms . ,gpu-act)
                (gpu-union-ms . ,gpu-uni)
                (gpu-gap-ms . ,gpu-gap)
                (gpu-cmds . ,gpu-cmds)
                (cpu-sched-ms . ,r.cpu-sched-ms)
                (peak-slabs . ,peak-slabs)
                (thinking-tokens . ,r.thinking-tokens-used)
                (thinking-budget . ,r.thinking-budget)
                (thinking-budget-forced? . ,r.thinking-budget-forced?)
                (receipt-obj . ,receipt-obj)
                (kv-scope . ,(and (or (kv-scope-explicit? r.gov)
                                      (fx> (string-length r.kv-admit-reason) 0))
                                  (kv-scope->hash r.gov r.kv-admit-reason))))))))))))

(def (maybe-pin-radix-ttl! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let-values (((adm? madm? plvl) (fabric-residency-state)))
      (let* ((decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1))
             (gpu-ok? (fabric-residency-gpu-dispatch-admissible? adm? madm? plvl))
             (pin-ok? (fabric-residency-pin-admissible? adm? madm? plvl)))
        (when (and (not r.disable-sharing?) r.seq (kv-disk-store-enabled?)
                   (fx>= r.plen s.tokens-per-block)
                   (or (not decoupled-ssm?)
                       (and gpu-ok?
                            (fx= r.prefill-pos r.plen)
                            (fx= (fxmodulo r.plen s.tokens-per-block) 0))))
          (let ((is-cart? (or (> r.spine-hash 0) (pair? r.prefix-entries)))
                (skey (kv-scope-composite-scope-key r.gov)))
            (if decoupled-ssm?
              ;; Decoupled SSM keeps synchronous snapshot persist to preserve sole-owner SSM slot.
              (let ((written (kv-disk-persist-prefix! r.seq r.pvec r.plen skey)))
                (when (and (fx> written 0) is-cart?)
                  (record-disk-cartridge-persist!)))
              ;; Async COW Tier-3 NVMe persist overlaps SHA-256 + disk IO behind GPU decode waves!
              (kv-disk-persist-prefix-async! r.id r.seq r.pvec r.plen skey is-cart?))))
        (let* ((has-spine? (and (not r.disable-sharing?) r.seq
                                (or (and (> r.spine-hash 0) (fx> r.spine-tok-len 0))
                                    (pair? r.prefix-entries))))
               (raw-ttl    (if (and r.tool-ttl-ms (fx> r.tool-ttl-ms 0)) r.tool-ttl-ms 0))
               (eff-ttl    (fabric-residency-effective-ttl-ms raw-ttl adm? madm? plvl))
               (has-session? (and (not r.disable-sharing?) r.session-id
                                  (fx> raw-ttl 0) r.seq)))
          (when (or has-session? has-spine?)
            (if (not pin-ok?)
              ;; Under high pressure (`lvl >= 2`) or breaker OPEN, actively release
              ;; stale session pins and suppress new HBM COW forks / spine pins!
              (begin
                (when (and has-session? r.session-id)
                  (let ((old (hash-get s.session-seqs r.session-id)))
                    (when old
                      (release-pinned-entry! s old #t)
                      (hash-remove! s.session-seqs r.session-id))))
                (atomic-fxbox-fetch-add! *rb-pin-pressure-suppressions* 1 (memory-order relaxed))
                (fabric-residency-governor-record-rollback-pin-suppression!))
              (let ((t-pin0 (now-s))
                    (now (now-ms)))
                (when (and has-session? (fx> eff-ttl 0))
                  (let ((bid (emmu-seq-block-at r.seq 0)))
                    (when (fx>= bid 0)
                      ;; Release any previous session entry BEFORE inserting the new
                      ;; `(r.phash, bid)` so an exact-prompt repeat never self-evicts.
                      (let ((old (hash-get s.session-seqs r.session-id)))
                        (when old
                          (when (pinned-session-seq old)
                            (detach-seq-block-isolated-layout! (pinned-session-seq old)))
                          (release-pinned-entry! s old #t)))
                      (radix-insert! s.radix r.phash bid now)
                      (radix-pin-ttl! s.radix r.phash now eff-ttl)
                      (let ((forked (emmu-seq-fork r.seq)))
                        (when forked
                          (req-thinking-governance-prepare-session-pin! r.id forked)
                          (hash-put! s.session-seqs r.session-id
                                     (make-hbm-pinned-session forked
                                                              r.pvec
                                                              r.phash
                                                              (+ now eff-ttl)
                                                              r.producer-key
                                                              now
                                                              (emmu-seq-block-count forked)
                                                              r.spine-hash
                                                              r.gov))))
                      (atomic-fxbox-fetch-add! s.ttl-pins 1 (memory-order relaxed)))))
                (when has-spine?
                  (pin-global-spine! s r now))
                (set! r.pin-ms (+ r.pin-ms (* (- (now-s) t-pin0) 1000.0)))))))))))

(def (save-clause-checkpoint! (st : server-state) (req : gen-req)
                              (pos : :fixnum) (tok-id : :fixnum)
                              (active-count : :fixnum))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((plan (solve-clause-cut-policy! st req active-count))
           (pol (online-exec-plan-cut-policy plan))
           (eff-pol (if (and (eq? pol 'keep) r.seq) 'keep 'replay))
           (sk (model-state-kind->symbol (c-kont-model-state-kind s.model)))
           (s-mode (if (req-needs-host-sampler? r) 'seeded 'greedy))
           (s-seed (let ((sp r.sampling))
                     (if sp (sampling-params-seed sp) 0))))
      (when r.ckpt
        (release-unified-checkpoint! r.ckpt)
        (set! r.ckpt #f))
      (let ((captured
             (with-catch
               (lambda (e) (display-exception e (host-console-error-port)) #f)
               (lambda ()
                 (capture-unified-checkpoint!
                   branch-id: r.id
                   incarnation: 1
                   generation: r.repairs-used
                   prompt-tag-name: 'kont-serve-clause-checkpoint
                   source-seq: (and (eq? eff-pol 'keep) r.seq)
                   state-kind: sk
                   cut-policy: eff-pol
                   materialized-kv-pos: (fxmax 0 pos)
                   pending-input-tok: tok-id
                   prefix-ids: r.gen-ids
                   prefix-text: ""
                   dfa-state: r.dfa-state
                   sampler-seed: s-seed
                   sampler-step: r.decode-step
                   sampling-mode: s-mode
                   custody-mode: (if s.linear-0ulp? 'audit-0ulp 'fast-commodity)
                   fact-revision: (fact-store-epoch s.facts)
                   producer-digest: r.producer-key
                   kv-scope-key: (kv-scope-composite-scope-key r.gov)
                   committed-output-pos: 0
                   external-receipt-count: (fact-store-write-count s.facts))))))
        ;; Fail closed if unified checkpoint capture failed; never set
        ;; `ckpt-saved? = #t` without a verifiable `unified-checkpoint` object!
        (set! r.ckpt captured)
        (if captured
          (begin
            (set! r.ckpt-saved? #t)
            ;; Record actual effective cut-policy after pressure demotion (`'keep -> 'replay`).
            (set! r.ckpt-cut-policy (unified-checkpoint-cut-policy captured))
            (set! r.ckpt-step r.decode-step)
            (set! r.ckpt-pos pos)
            (set! r.ckpt-last-tok tok-id)
            (set! r.ckpt-gen-ids r.gen-ids)
            (set! r.ckpt-dfa-state r.dfa-state))
          (set! r.ckpt-saved? #f))))))

(def (effective-step-bitset! (st : server-state) (req : gen-req))
  => :t
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((base-bs
           (if (null? r.repair-rules)
             r.bitset
             (let* ((tail (decode-token-list s.tok (take-recent-ids r.gen-ids 16)))
                    (banned-digits (compute-contextual-banned-digits r.repair-rules tail)))
               (if (null? banned-digits)
                 r.bitset
                 (let ((sbs (or r.step-bitset
                                (let ((created (emmu-bitset-create (c-kont-model-vocab-size s.model))))
                                  (set! r.step-bitset created)
                                  created))))
                   (apply-contextual-digit-mask! sbs r.bitset s.digit-table banned-digits)))))))
      (req-thinking-channel-step-bitset! s r base-bs))))

(def (apply-repair-constraints! (st : server-state) (req : gen-req) (violation : :list))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((V (c-kont-model-vocab-size s.model))
           (bans (cdr (assq 'bans violation)))
           (ctx-rule (and r.contract (make-contextual-rule violation r.contract)))
           (t-bs0 (now-s)))
      (unless r.bitset
        (let ((bs (emmu-bitset-create V)))
          (emmu-bitset-set-all! bs)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (when r.bitset
        (apply-repair-bans! s.tok r.bitset bans))
      (when ctx-rule
        (set! r.repair-rules (cons ctx-rule r.repair-rules)))
      (set! r.check-ms (+ r.check-ms (* (- (now-s) t-bs0) 1000.0))))))

(def (validate-clause-full! (st : server-state) (req : gen-req) (txt : :string))
  => :pair
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((inv (req-consume-fact-invalidation! r)))
      (if inv
        (begin
          (set! r.fact-inv-count (fx+ r.fact-inv-count 1))
          (cons #f inv))
        (let ((vres (validate-plan-text r.contract txt)))
          (if (not (car vres))
            vres
            (if (and r.contract (plan-contract-use-live-facts? r.contract))
              (let ((fres (fact-store-check-snapshot!
                            s.facts r.id (extract-quote-ids txt)
                            (plan-contract-max-budget r.contract))))
                (unless (car fres)
                  (set! r.fact-inv-count (fx+ r.fact-inv-count 1)))
                fres)
              vres)))))))

(def (trigger-plan-rollback! (st : server-state) (req : gen-req) (violation : :list))
  => :boolean
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((rule (cdr (assq 'rule violation)))
          (off (cdr (assq 'offending violation))))
      (when r.in-repair?
        (set! r.recompute-ms (+ r.recompute-ms (* (- (now-s) r.repair-t0) 1000.0))))
      (when (fx= r.repairs-used 0)
        (set! r.cow-copy-base (emmu-arena-cow-copy-blocks s.arena)))
      ;; 0. Discard buffered tentative SSE tokens & clear tentative fact deps (never leak!)
      (discard-sse-buf! s r)
      (fact-store-unbind-req! s.facts r.id)
      (atomic-fxbox-set! r.fact-inv-flag 0 (memory-order release))
      ;; 1. Compile/update static + contextual 151,936-vocab GPU repair bitset
      (apply-repair-constraints! s r violation)
      ;; 2. Release invalid suffix COW slabs
      (let ((t-rel0 (now-s)))
        (when r.seq
          (emmu-seq-release-all! r.seq)
          (set! r.seq #f))
        (set! r.release-ms (+ r.release-ms (* (- (now-s) t-rel0) 1000.0))))
      ;; 3. Resume validated clause checkpoint via compile-time specialized
      ;;    `with-certified-effects` (`'tail-resumptive` — zero continuation capture,
      ;;    eliminating unnecessary `resume-multishot` stack promotion!).
      (let* ((t-rst0 (now-s))
             (sk (model-state-kind->symbol (c-kont-model-state-kind s.model)))
             (u-ckpt r.ckpt)
             (had-ckpt-seq? (and u-ckpt
                                 (eq? (unified-checkpoint-cut-policy u-ckpt) 'keep)
                                 (unified-checkpoint-kv-seq u-ckpt)
                                 #t))
             (resumed
              (with-certified-effects
                ((serve-rollback (ckpt k)
                   ;; /b: Strictly require a saved unified checkpoint verified
                   ;; through `restore-unified-checkpoint!` with live `fact-store-epoch`;
                   ;; NEVER fall back to unverified `replay-checkpoint-prefix!` when `ckpt` is `#f`.
                   (if (and r.ckpt-saved? ckpt)
                     (let ((rv (with-catch
                                 (lambda (e) (display-exception e (host-console-error-port)) #f)
                                 (lambda ()
                                   (restore-unified-checkpoint!
                                     ckpt
                                     expected-state-kind: sk
                                     current-producer-digest: r.producer-key
                                     current-committed-pos: 0
                                     current-external-receipts: (fact-store-write-count s.facts)
                                     current-fact-revision: (fact-store-epoch s.facts)
                                     next-generation: (fx+ r.repairs-used 1))))))
                       (if (not rv)
                         (k #f)
                         (let ((rseq (checkpoint-restore-view-seq rv)))
                           (if rseq
                             (k rseq)
                             ;; Fail-closed before GPU replay when residency breaker is OPEN.
                             (if (not (fabric-residency-current-gpu-dispatch-admissible?))
                               (begin
                                 (atomic-fxbox-fetch-add! *rb-replay-pressure-denials* 1 (memory-order relaxed))
                                 (fabric-residency-governor-record-rollback-replay-denial!)
                                 (k #f))
                               (let ((ok? (replay-checkpoint-prefix! s r)))
                                 (k (if ok? r.seq #f))))))))
                     (k #f))))
                (perform! 'serve-rollback u-ckpt))))
        (set! r.restore-ms (+ r.restore-ms (* (- (now-s) t-rst0) 1000.0)))
        (if (not resumed)
          (begin
            (set! r.seq #f)
            #f)
          (begin
            (set! r.seq resumed)
            (set! r.decode-step r.ckpt-step)
            (set! r.last-tok r.ckpt-last-tok)
            (set! r.gen-ids r.ckpt-gen-ids)
            (when (pair? r.logprob-entries)
              (let ((drop-n (fxmax 0 (fx- (length r.logprob-entries) r.ckpt-step))))
                (let dlp ((xs r.logprob-entries :- :list) (k drop-n :- :fixnum))
                  (if (or (null? xs) (fx<= k 0))
                    (set! r.logprob-entries xs)
                    (dlp (cdr xs) (fx- k 1))))))
            (set! r.dfa-state r.ckpt-dfa-state)
            (set! r.rb-ckpt-step r.ckpt-step)
            (set! r.rb-ckpt-gen-ids r.ckpt-gen-ids)
            (set! r.prefill-pos
                  (cond
                   ((fx> r.ckpt-step 0) r.plen)
                   (had-ckpt-seq? (fxmax 0 (fx- r.plen 1)))
                   (else 0)))
            (set! r.repairs-used (fx+ r.repairs-used 1))
            (set! r.violations
                  (cons `((rule . ,rule)
                          (offending . ,off)
                          (rollback-step . ,r.ckpt-step))
                        r.violations))
            (set! r.in-repair? #t)
            (set! r.repair-t0 (now-s))
            (atomic-fxbox-fetch-add! s.plan-repairs 1 (memory-order relaxed))
            #t))))))
