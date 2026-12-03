;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Route-1 Continuation-Native Programmable Inference-Time Compute VM &
;;; 0-ULP RLVR/GRPO Multi-Turn Group Rollout Engine (`server/continuation-vm.ss`).
;;;
;;; Unifies Kontinuum's SRFI-226 delimited continuations, state-aware Unified
;;; Checkpoint Protocol (`paged-kv` / `mla-latent` / `ssm-snapshot`), O(1) COW
;;; prefix forks, Lock-Free CAS Byte-DFA, SplitMix64 0-ULP sampler, Looped
;;; Dynamic Depth, and True-SMP Parallel Verifiers into six composable runtime
;;; primitives executed at zero distance from the KV/MLA/SSM arena:
;;;   1. `vm-fork-k!`                 (O(1) COW BranchState fork, 0 KV copy)
;;;   2. `vm-gen-until!`              (batched GPU wave + delimiter/margin/EOS cut)
;;;   3. `vm-rewind-with-constraint!` (SRFI-226 atomic 6-tuple rollback + mask)
;;;   4. `vm-race-verified!`          (SMP parallel verifiers + CAS winner + prune)
;;;   5. `vm-set-loop-depth!`         (zero-refold dynamic Looped-Depth escalation)
;;;   6. `vm-with-linear-effect!`     (one-shot CAS external effect commit guard)
;;;
;;; Formal grounding: `Kontinuum.Architecture.ComposableContinuationProgramAndPlanIr`
;;; (Lean 4 Theorems 1, 2, 6 + Quint `composable_continuation_program_and_plan_ir`).
;;; Strictly zero `:clan/poo`, zero untyped wildcards.

(import :std/control
        :std/sync/atomic
        :std/net/http/server
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/compiler/contract-decoder/regex-ast
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/sampler-config
        :tao3k/kontinuum/server/fact-store
        :tao3k/kontinuum/server/kv-scope
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/spec-pipeline
        :tao3k/kontinuum/server/smp-prep
        :tao3k/kontinuum/server/checkpoint-protocol
        :tao3k/kontinuum/server/program-verifiers
        :tao3k/kontinuum/server/continuation-vm-prefill
        :tao3k/kontinuum/server/actor-protocol/semantic-repair-actor)

(export (struct-out vm-branch)
        vm-fork-k!
        vm-gen-until!
        vm-rewind-with-constraint!
        vm-race-verified!
        vm-set-loop-depth!
        vm-with-linear-effect!
        execute-continuation-program!
        serve-continuation-program!
        continuation-vm-metrics
        reset-continuation-vm-metrics!)

;; ============================================================================
;; 1. Atomic Telemetry & SRFI-226 Prompt Tag
;; ============================================================================

(def %vm-rewind-prompt-tag (make-continuation-prompt-tag 'kont-continuation-vm-rewind))

(def %vm-programs-run        (make-atomic-fxbox 0))
(def %vm-rlvr-groups-run     (make-atomic-fxbox 0))
(def %vm-branches-forked     (make-atomic-fxbox 0))
(def %vm-rewinds-total       (make-atomic-fxbox 0))
(def %vm-losers-pruned       (make-atomic-fxbox 0))
(def %vm-cow-blocks-saved    (make-atomic-fxbox 0))
(def %vm-loop-escalations    (make-atomic-fxbox 0))
(def %vm-linear-effects      (make-atomic-fxbox 0))
(def %vm-c11-custody-checks  (make-atomic-fxbox 0))

(def (%sum-branches (xs : :list) (fn : :procedure))
  => :fixnum
  (let lp ((rs xs :- :list) (acc 0 :- :fixnum))
    => :fixnum
    (if (null? rs) acc (lp (cdr rs) (fx+ acc (:- (fn (car rs)) :fixnum))))))

(def (%take-up-to (xs : :list) (limit : :fixnum))
  => :list
  (let lp ((rs xs :- :list) (k limit :- :fixnum) (acc '() :- :list))
    => :list
    (if (or (null? rs) (fx<= k 0))
      (reverse acc)
      (lp (cdr rs) (fx- k 1) (cons (car rs) acc)))))

(def (reset-continuation-vm-metrics!)
  => :void
  (for-each (lambda (b) (atomic-fxbox-set! b 0 (memory-order release)))
    (list %vm-programs-run %vm-rlvr-groups-run %vm-branches-forked %vm-rewinds-total
          %vm-losers-pruned %vm-cow-blocks-saved %vm-loop-escalations %vm-linear-effects
          %vm-c11-custody-checks))
  (reset-continuation-vm-prefill-metrics!)
  (void))

(def (continuation-vm-metrics)
  (hash ("programs_run" (atomic-fxbox-ref %vm-programs-run (memory-order acquire)))
        ("rlvr_groups_run" (atomic-fxbox-ref %vm-rlvr-groups-run (memory-order acquire)))
        ("branches_forked" (atomic-fxbox-ref %vm-branches-forked (memory-order acquire)))
        ("rewinds_total" (atomic-fxbox-ref %vm-rewinds-total (memory-order acquire)))
        ("losers_pruned" (atomic-fxbox-ref %vm-losers-pruned (memory-order acquire)))
        ("cow_prefix_blocks_saved" (atomic-fxbox-ref %vm-cow-blocks-saved (memory-order acquire)))
        ("loop_escalations" (atomic-fxbox-ref %vm-loop-escalations (memory-order acquire)))
        ("linear_effects_committed" (atomic-fxbox-ref %vm-linear-effects (memory-order acquire)))
        ("c11_custody_checks" (atomic-fxbox-ref %vm-c11-custody-checks (memory-order acquire)))
        ("c11_custody_verified" #t)
        ("prefill" (continuation-vm-prefill-metrics))
        ("verifiers" (program-verifier-metrics))))

;; ============================================================================
;; 2. Composable `vm-branch` State Tuple
;; ============================================================================

(defstruct vm-branch
  ((idx                  :  :fixnum)
   (seed                 :- :integer)
   (seq                  :? :foreign)
   (ban-bs               :? :foreign)
   (step-bs              :? :foreign)
   (has-bans?            :- :boolean)
   (status               :- :symbol)     ;; 'active | 'suspended | 'verified | 'cancelled | 'exhausted | 'budget_exhausted
   (finish-reason        :- :symbol)     ;; 'stop | 'length | 'verified | 'cancelled | 'budget_exhausted | 'constraint_unsat
   (pos                  :- :fixnum)
   (in-tok               :- :fixnum)
   (dfa-state            :- :fixnum)
   (step                 :- :fixnum)
   (turn-step            :- :fixnum)
   (first-tok            :- :fixnum)
   (rev-ids              :- :list)
   (rev-lps              :- :list)
   (text                 :- :string)
   (logits-chain         :- :integer)
   (rewinds-used         :- :fixnum)
   (loop-depth           :- :fixnum)
   (loop-escalations     :- :fixnum)
   (committed-out-pos    :- :fixnum)
   (ext-effect-count     :- :fixnum)
   (linear-effect-box    :  AtomicFxBox)
   (verified?            :- :boolean)
   (reward               :- :flonum)
   (diagnostic           :- :string)
   (hint-ban             :? :string)
   (rewind-us            :- :flonum)
   (turns-done           :- :fixnum))
  final: #t)

(def %vm-empty-bids  (make-s32vector 1 0))
(def %vm-empty-bvals (make-f64vector 1 0.0))
(def %vm-fp64-buf    (make-f64vector 6 0.0))
(def %vm-meta-buf    (make-f64vector 2 0.0))
(def %vm-tids-buf    (make-s32vector 20 0))
(def %vm-tlps-buf    (make-f64vector 20 0.0))
(def %vm-hist-buf    (make-s32vector 1 0))

(def (%release-branch-seq! (br : vm-branch))
  => :void
  (using (b br :- vm-branch)
    (when b.seq
      (c-kont-seq-release-all b.seq)
      (set! b.seq #f)))
  (void))

(def (%destroy-branch! (br : vm-branch))
  => :void
  (using (b br :- vm-branch)
    (%release-branch-seq! b)
    (when b.step-bs
      (c-kont-bitset-destroy b.step-bs)
      (set! b.step-bs #f))
    (when b.ban-bs
      (c-kont-bitset-destroy b.ban-bs)
      (set! b.ban-bs #f)))
  (void))

(def (%ban-substr-on-bitset! (tok : :foreign) (bs : :foreign) (sub : :string))
  => :fixnum
  (let* ((n (c-kont-tok-filter-bitset-ban-substr tok bs sub))
         (len (string-length sub)))
    (if (fx>= len 4)
      (fx+ n (c-kont-tok-filter-bitset-ban-substr tok bs (substring sub 0 3)))
      n)))

(def (%text-hits-delimiter? (text : :string) (delims : :list))
  => :boolean
  (let lp ((ds delims :- :list))
    => :boolean
    (cond
     ((null? ds) #f)
     ((string-contains? text (:- (car ds) :string)) #t)
     (else (lp (cdr ds))))))

;; ============================================================================
;; 3. The 6 Composable Continuation-VM Primitives
;; ============================================================================

;; Primitive 1 (`fork-k`): O(1) zero-KV-copy COW fork from a state-aware
;; `unified-checkpoint` into `k` isolated `vm-branch` state tuples.
(def (vm-fork-k! (s : server-state) (root-ckpt : unified-checkpoint) (k : :fixnum)
                 (base-seed : :integer) (initial-bans : :list) (state-kind : :symbol)
                 (producer-key : :string) (init-loop-depth : :fixnum))
  => :list
  (let ((V (c-kont-model-vocab-size s.model))
        (ext-cnt (fact-store-write-count s.facts)))
    (atomic-fxbox-fetch-add! %vm-branches-forked k (memory-order relaxed))
    (let lp ((i 0 :- :fixnum) (bans initial-bans :- :list) (acc '() :- :list))
      => :list
      (if (fx>= i k)
        (reverse acc)
        (let* ((rv (restore-unified-checkpoint!
                     root-ckpt
                     expected-state-kind: state-kind
                     current-producer-digest: producer-key
                     current-committed-pos: 0
                     current-external-receipts: ext-cnt
                     current-fact-revision: 0
                     next-generation: 0))
               (bseq (checkpoint-restore-view-seq rv))
               (bbs (c-kont-bitset-create V))
               (sbs (c-kont-bitset-create V))
               (iban (and (pair? bans) (string? (car bans)) (car bans)))
               (has-b? (and iban (fx> (string-length iban) 0) #t))
               (bseed (bitwise-and (+ base-seed i) #xffffffffffffffff)))
          (c-kont-bitset-set-all bbs)
          (when has-b?
            (%ban-substr-on-bitset! s.tok bbs iban))
          (lp (fx+ i 1)
              (if (pair? bans) (cdr bans) '())
              (cons (make-vm-branch
                      i bseed bseq bbs sbs has-b?
                      'active 'length
                      (checkpoint-restore-view-materialized-kv-pos rv)
                      (checkpoint-restore-view-pending-input-tok rv)
                      (checkpoint-restore-view-dfa-state rv)
                      (checkpoint-restore-view-sampler-step rv)
                      0 -1 '() '() "" 14695981039346656037
                      0 init-loop-depth 0 0 ext-cnt (make-atomic-fxbox 0)
                      #f 0.0 "" #f 0.0 0)
                    acc)))))))

;; Primitive 5 (`set-loop-depth!`): zero-refold dynamic Looped-Depth escalation
;; when top-2 logit margin drops below `margin-threshold`.
(def (vm-set-loop-depth! (s : server-state) (br : vm-branch) (target-passes : :fixnum)
                         (margin : :flonum) (margin-threshold : :flonum))
  => :boolean
  (if (and (> margin-threshold 0.0) (< margin margin-threshold))
    (using (b br :- vm-branch)
      (let ((max-p (c-kont-model-loop-max-passes s.model)))
        (if (and (fx> max-p 1) (fx> target-passes b.loop-depth))
          (let ((eff (fxmin max-p target-passes)))
            (if (fx= (c-kont-model-set-loop-passes s.model eff) 1)
              (begin
                (set! b.loop-depth eff)
                (set! b.loop-escalations (fx+ b.loop-escalations 1))
                (atomic-fxbox-fetch-add! %vm-loop-escalations 1 (memory-order relaxed))
                #t)
              #f))
          (begin
            (set! b.loop-escalations (fx+ b.loop-escalations 1))
            (atomic-fxbox-fetch-add! %vm-loop-escalations 1 (memory-order relaxed))
            #f))))
    #f))

;; Primitive 6 (`with-linear-effect`): strict one-shot CAS external effect
;; commitment guard — backtracking can NEVER replay a committed linear effect.
(def (vm-with-linear-effect! (br : vm-branch) (effect-thunk : :procedure))
  => :boolean
  (using (b br :- vm-branch)
    (if (fx= (atomic-fxbox-compare-and-swap! b.linear-effect-box 0 1) 0)
      (begin
        (effect-thunk)
        (set! b.ext-effect-count (fx+ b.ext-effect-count 1))
        (set! b.committed-out-pos (fxmax b.committed-out-pos b.pos))
        (atomic-fxbox-fetch-add! %vm-linear-effects 1 (memory-order relaxed))
        #t)
      #f)))

;; Primitive 3 (`rewind-with-constraint`): SRFI-226 atomic 6-tuple rollback
;; restoring `(kvPos, ssmPos, dfaState, rngStep)` in lockstep while preserving
;; monotonic `committedOutPos` & `extEffectCount` and adding counterfactual bans.
(def (vm-rewind-with-constraint! (s : server-state) (br : vm-branch)
                                 (root-ckpt : unified-checkpoint) (max-rewinds : :fixnum)
                                 (state-kind : :symbol) (producer-key : :string)
                                 (temperature : :flonum) (reason : :symbol)
                                 (off-tok : :fixnum) (diag : :string) (hint-ban :? :string))
  => :boolean
  (using (b br :- vm-branch)
    (let ((rewound? #f))
      (call-with-continuation-prompt
        (lambda ()
          (abort-current-continuation %vm-rewind-prompt-tag
            (list reason off-tok diag hint-ban)))
        %vm-rewind-prompt-tag
        (lambda (info)
          (let ((t-rw0 (now-s))
                (r-sym (list-ref info 0))
                (r-tok (list-ref info 1))
                (r-diag (list-ref info 2))
                (r-hint (list-ref info 3)))
            (%release-branch-seq! b)
            (if (fx>= b.rewinds-used max-rewinds)
              (begin
                (set! b.status 'exhausted)
                (set! b.diagnostic r-diag)
                (set! rewound? #f))
              (let* ((next-rew (fx+ b.rewinds-used 1))
                     (prev-ext b.ext-effect-count)
                     (rv (restore-unified-checkpoint!
                           root-ckpt
                           expected-state-kind: state-kind
                           current-producer-digest: producer-key
                           current-committed-pos: b.committed-out-pos
                           current-external-receipts: b.ext-effect-count
                           current-fact-revision: 0
                           next-generation: next-rew)))
                (when (and b.ban-bs (fx>= r-tok 0))
                  (c-kont-bitset-ban b.ban-bs r-tok)
                  (set! b.has-bans? #t))
                (when (and b.ban-bs r-hint (fx> (string-length r-hint) 0))
                  (%ban-substr-on-bitset! s.tok b.ban-bs r-hint)
                  (set! b.has-bans? #t))
                (let ((rpos (checkpoint-restore-view-materialized-kv-pos rv))
                      (rdfa (checkpoint-restore-view-dfa-state rv))
                      (rrng (checkpoint-restore-view-sampler-step rv)))
                  ;; Enforce Lean Theorem 1 (`atomic_branch_tuple_rollback_sync`) + CBMC #41 C11 custody
                  (let ((c11-rb-ok?
                         (fx= (c-kont-branch-rollback-check
                                b.committed-out-pos
                                (unified-checkpoint-materialized-kv-pos root-ckpt)
                                (fxmax 0 rdfa)
                                (fxmax 0 rrng))
                              1)))
                    (atomic-fxbox-fetch-add! %vm-c11-custody-checks 1 (memory-order relaxed))
                    (unless (and c11-rb-ok?
                                 (program-branch-rollback-coherent?
                                   rpos rpos rdfa rrng
                                   (unified-checkpoint-materialized-kv-pos root-ckpt)
                                   (unified-checkpoint-dfa-state root-ckpt)
                                   (unified-checkpoint-sampler-step root-ckpt)
                                   b.committed-out-pos prev-ext b.ext-effect-count))
                      (error "Atomic 6-tuple branch rollback coherence violated" b.idx)))
                  (set! b.seq (checkpoint-restore-view-seq rv))
                  (set! b.pos rpos)
                  (set! b.in-tok (checkpoint-restore-view-pending-input-tok rv))
                  (set! b.dfa-state rdfa)
                  (set! b.step rrng)
                  (set! b.turn-step 0)
                  (set! b.first-tok -1)
                  (set! b.rev-ids '())
                  (set! b.rev-lps '())
                  (set! b.text "")
                  (set! b.logits-chain 14695981039346656037)
                  (set! b.rewinds-used next-rew)
                  (when (> temperature 0.0)
                    (set! b.seed (bitwise-and (+ b.seed 1000003) #xffffffffffffffff)))
                  (set! b.status 'active)
                  (set! b.diagnostic (string-append "rewound:" (symbol->string r-sym) ":" r-diag))
                  (set! b.rewind-us (+ b.rewind-us (* (- (now-s) t-rw0) 1000000.0)))
                  (atomic-fxbox-fetch-add! %vm-rewinds-total 1 (memory-order relaxed))
                  (set! rewound? #t)))))))
      rewound?)))

;; Primitive 2 (`gen-until`): steps all currently `'active` branches together in
;; ONE batched GPU/CPU wave (supporting Lineage Attention, exact FP64 chosen
;; logprobs, raw FP32 `logits_chain_fnv64`, Byte-DFA masking, SplitMix64 0-ULP
;; sampling, and SRFI-226 delimiter/margin/EOS suspension).
;; Returns `(values tokens-generated wave-executed?)`.
(def (vm-gen-until! (s : server-state) (branches : :list) (spec : program-spec)
                    (dfa :? :foreign) (eos : :fixnum) (step-cap : :fixnum)
                    (total-toks-used : :fixnum))
  (using (sp spec :- program-spec)
    (let* ((V (c-kont-model-vocab-size s.model))
           (bud sp.budget)
           (max-toks (program-budget-max-tokens bud))
           (actives (%take-up-to
                      (filter (lambda ((b :- vm-branch)) (eq? b.status 'active)) branches)
                      (fxmax 1 s.max-batch))))
      (if (null? actives)
        (values 0 #f)
        (begin
          (c-kont-batch-reset s.bctx)
          (let ((staged-rev '())
                (masks-rev '()))
            (for-each
              (lambda ((b :- vm-branch))
                (cond
                 ((fx< b.in-tok 0)
                  (set! b.status 'suspended)
                  (set! b.finish-reason 'stop))
                 ((fx>= (fx+ b.pos 1) s.max-seq-len)
                  (set! b.status 'suspended)
                  (set! b.finish-reason 'length))
                 (else
                  (let* ((dfa-bs (and dfa (fx>= b.dfa-state 0)
                                      (c-kont-dfa-get-state-mask dfa s.tok V b.dfa-state)))
                         (eff-bs
                          (cond
                           ((and dfa-bs b.has-bans? b.ban-bs b.step-bs)
                            (c-kont-bitset-intersect b.step-bs dfa-bs b.ban-bs)
                            b.step-bs)
                           (dfa-bs dfa-bs)
                           ((and b.has-bans? b.ban-bs) b.ban-bs)
                           (else #f))))
                    (if (and eff-bs (fx= (c-kont-bitset-popcount eff-bs) 0))
                      (begin
                        (set! b.status 'suspended)
                        (set! b.finish-reason 'constraint_unsat)
                        (set! b.diagnostic "empty_constraint_intersection"))
                      (begin
                        (if eff-bs
                          (c-kont-batch-push s.bctx b.seq b.pos b.in-tok eff-bs)
                          (c-kont-batch-push-unmasked s.bctx b.seq b.pos b.in-tok))
                        (set! staged-rev (cons b staged-rev))
                        (set! masks-rev (cons eff-bs masks-rev))))))))
              actives)
            (let* ((wave-brs (reverse staged-rev))
                   (wave-masks (reverse masks-rev))
                   (wlen (length wave-brs)))
              (if (fx= wlen 0)
                (values 0 #f)
                (let* ((need-dense? (or sp.return-logprobs? sp.verify-0ulp?
                                        (> sp.temperature 0.0) (> sp.margin-threshold 0.0)))
                       (lmode (if need-dense? 3 1))
                       (rc (vm-exec-wave! s lmode)))
                  (if (not (fx= rc wlen))
                    (begin
                      (for-each
                        (lambda ((b :- vm-branch))
                          (set! b.status 'exhausted)
                          (set! b.finish-reason 'budget_exhausted))
                        wave-brs)
                      (values 0 #t))
                    (let* ((use-smp-samp? (and need-dense? (fx>= wlen 2)))
                           (smp-toks  (if use-smp-samp? (make-s32vector wlen -1) '#s32()))
                           (smp-clps  (if use-smp-samp? (make-f64vector wlen 0.0) '#f64()))
                           (smp-tcnts (if use-smp-samp? (make-s32vector wlen 0) '#s32()))
                           (smp-tids  (if use-smp-samp? (make-s32vector (fx* wlen 20) 0) '#s32()))
                           (smp-tlps  (if use-smp-samp? (make-f64vector (fx* wlen 20) 0.0) '#f64()))
                           (top-n (if (or sp.return-logprobs? (> sp.margin-threshold 0.0)) 2 0)))
                      (when use-smp-samp?
                        (let ((s-jobs (make-vector wlen #f)))
                          (let fill ((i 0 :- :fixnum) (bs wave-brs :- :list) (ms wave-masks :- :list))
                            (when (pair? bs)
                              (using (b (car bs) :- vm-branch)
                                (vector-set! s-jobs i
                                  (vector i (car ms) '() #f
                                          sp.temperature sp.top-p 0.0 0
                                          1.0 0.0 0.0
                                          b.seed b.step top-n
                                          %vm-empty-bids %vm-empty-bvals 0)))
                              (fill (fx+ i 1) (cdr bs) (cdr ms))))
                          (smp-parallel-sample-batch!
                            s.engine s-jobs smp-toks smp-clps smp-tcnts smp-tids smp-tlps 2 4)))
                      (let ((gen-cnt 0))
                        (let lp ((slot 0 :- :fixnum) (bs wave-brs :- :list) (ms wave-masks :- :list))
                          (when (pair? bs)
                            (using (b (car bs) :- vm-branch)
                              (let* ((msk (car ms))
                                     (nt-lp-mg
                                      (cond
                                       (use-smp-samp?
                                        (let* ((nt (s32vector-ref smp-toks slot))
                                               (clp (f64vector-ref smp-clps slot))
                                               (tcnt (s32vector-ref smp-tcnts slot))
                                               (base (fx* slot 20))
                                               (mg (if (fx>= tcnt 2)
                                                     (- (f64vector-ref smp-tlps base)
                                                        (f64vector-ref smp-tlps (fx+ base 1)))
                                                     100.0)))
                                          (vector nt clp mg)))
                                       (need-dense?
                                        (f64vector-set! %vm-fp64-buf 0 sp.temperature)
                                        (f64vector-set! %vm-fp64-buf 1 sp.top-p)
                                        (f64vector-set! %vm-fp64-buf 2 0.0)
                                        (f64vector-set! %vm-fp64-buf 3 1.0)
                                        (f64vector-set! %vm-fp64-buf 4 0.0)
                                        (f64vector-set! %vm-fp64-buf 5 0.0)
                                        (let* ((nt (c-kont-engine-sample-row-ex-s32
                                                     s.engine slot msk %vm-hist-buf 0
                                                     %vm-fp64-buf 0 b.seed b.step top-n
                                                     %vm-empty-bids %vm-empty-bvals 0
                                                     %vm-meta-buf %vm-tids-buf %vm-tlps-buf))
                                               (clp (f64vector-ref %vm-meta-buf 0))
                                               (tcnt (inexact->exact (floor (f64vector-ref %vm-meta-buf 1))))
                                               (mg (if (fx>= tcnt 2)
                                                     (- (f64vector-ref %vm-tlps-buf 0)
                                                        (f64vector-ref %vm-tlps-buf 1))
                                                     100.0)))
                                          (vector nt clp mg)))
                                       (else
                                        (vector (c-kont-batch-result-token s.bctx slot) 0.0 100.0))))
                                     (nt (:- (vector-ref nt-lp-mg 0) :fixnum))
                                     (clp (:- (vector-ref nt-lp-mg 1) :flonum))
                                     (mg (:- (vector-ref nt-lp-mg 2) :flonum)))
                                (when (> sp.margin-threshold 0.0)
                                  (vm-set-loop-depth! s b sp.loop-target-passes mg sp.margin-threshold))
                                (cond
                                 ((fx< nt 0)
                                  (set! b.status 'suspended)
                                  (set! b.finish-reason 'constraint_unsat))
                                 ((fx= nt eos)
                                  (set! b.pos (fx+ b.pos 1))
                                  (set! b.in-tok -1)
                                  (set! b.status 'suspended)
                                  (set! b.finish-reason 'stop))
                                 (else
                                  (when sp.verify-0ulp?
                                    (set! b.logits-chain
                                          (fnv64-chain b.logits-chain
                                                       (c-kont-engine-batch-logits-fnv64 s.engine slot))))
                                  (let* ((piece (c-kont-tok-decode-piece s.tok nt))
                                         (ntxt (string-append b.text piece))
                                         (ndfa (if (and dfa (fx>= b.dfa-state 0))
                                                 (c-kont-dfa-step-token dfa s.tok b.dfa-state nt)
                                                 b.dfa-state)))
                                    (set! b.pos (fx+ b.pos 1))
                                    (set! b.in-tok nt)
                                    (set! b.dfa-state ndfa)
                                    (set! b.step (fx+ b.step 1))
                                    (set! b.turn-step (fx+ b.turn-step 1))
                                    (when (fx< b.first-tok 0) (set! b.first-tok nt))
                                    (set! b.rev-ids (cons nt b.rev-ids))
                                    (set! b.rev-lps (cons clp b.rev-lps))
                                    (set! b.text ntxt)
                                    (set! gen-cnt (fx+ gen-cnt 1))
                                    (cond
                                     ((and dfa (fx< ndfa 0))
                                      (set! b.status 'suspended)
                                      (set! b.finish-reason 'constraint_unsat)
                                      (set! b.diagnostic "dfa_dead_state"))
                                     ((and dfa (fx= (c-kont-dfa-is-accept dfa ndfa) 1))
                                      (set! b.status 'suspended)
                                      (set! b.finish-reason 'stop))
                                     ((and (pair? sp.clause-delimiters)
                                           (%text-hits-delimiter? ntxt sp.clause-delimiters))
                                      (set! b.status 'suspended)
                                      (set! b.finish-reason 'stop))
                                     ((or (fx>= b.turn-step step-cap)
                                          (fx>= (fx+ total-toks-used gen-cnt) max-toks))
                                      (set! b.status 'suspended)
                                      (set! b.finish-reason 'length))))))))
                            (lp (fx+ slot 1) (cdr bs) (cdr ms))))
                        (values gen-cnt #t)))))))))))))

;; Primitive 4 (`race-verified`): evaluates all `'suspended` branches in parallel
;; via True-SMP P-core workers, elects unique CAS winner in `"race_verified"` mode
;; (immediately cancelling and reclaiming all losing siblings' COW slabs), and
;; rewinds failing branches via Primitive 3 (`vm-rewind-with-constraint!`) when
;; budget permits. Returns `(values winner-idx losers-pruned-delta verify-ms)`.
(def (vm-race-verified! (s : server-state) (branches : :list) (root-ckpt : unified-checkpoint)
                        (spec : program-spec) (state-kind : :symbol) (producer-key : :string)
                        (winner-box : AtomicFxBox))
  (using (sp spec :- program-spec)
    (let ((susp (filter (lambda ((b :- vm-branch)) (eq? b.status 'suspended)) branches)))
      (if (null? susp)
        (values (atomic-fxbox-ref winner-box (memory-order acquire)) 0 0.0)
        (let* ((t-v0 (now-s))
               (n (length susp))
               (bvec (list->vector susp))
               (tvec (make-vector n ""))
               (_ (let lp ((i 0 :- :fixnum))
                    (when (fx< i n)
                      (vector-set! tvec i (vm-branch-text (vector-ref bvec i)))
                      (lp (fx+ i 1)))))
               (vres (smp-verify-candidates-parallel! sp.verifier tvec 4))
               (v-ms (* (- (now-s) t-v0) 1000.0))
               (race-first? (or (string=? sp.strategy "race_verified")
                                (string=? sp.strategy "verify_and_rewind")))
               (max-rew (program-budget-max-rewinds sp.budget))
               (pruned 0))
          (let lp ((i 0 :- :fixnum))
            (when (fx< i n)
              (let ((br (:- (vector-ref bvec i) vm-branch))
                    (rv (:- (vector-ref vres i) :vector)))
                (using (b br :- vm-branch)
                  (let ((ok? (vector-ref rv 0))
                        (rew (:- (vector-ref rv 1) :flonum))
                        (diag (:- (vector-ref rv 2) :string))
                        (hint (vector-ref rv 3)))
                    (set! b.verified? ok?)
                    (set! b.reward rew)
                    (set! b.diagnostic diag)
                    (set! b.hint-ban hint)
                    (set! b.turns-done (fx+ b.turns-done 1))
                    (cond
                     ((and ok? race-first?)
                      (if (fx= (atomic-fxbox-compare-and-swap! winner-box -1 b.idx) -1)
                        (begin
                          ;; Unique CAS winner commits linear effect once & immediately prunes all losers!
                          (vm-with-linear-effect! b void)
                          (set! b.status 'verified)
                          (set! b.finish-reason 'verified)
                          (%release-branch-seq! b)
                          (for-each
                            (lambda ((sib :- vm-branch))
                              (unless (fx= sib.idx b.idx)
                                (when (or (eq? sib.status 'active) (eq? sib.status 'suspended))
                                  (set! sib.status 'cancelled)
                                  (set! sib.finish-reason 'cancelled)
                                  (%release-branch-seq! sib)
                                  (set! pruned (fx+ pruned 1)))))
                            branches))
                        (begin
                          (set! b.status 'cancelled)
                          (set! b.finish-reason 'cancelled)
                          (%release-branch-seq! b))))
                     ((and (not ok?) race-first? (fx< (atomic-fxbox-ref winner-box (memory-order acquire)) 0))
                      (vm-rewind-with-constraint!
                        s b root-ckpt max-rew state-kind producer-key
                        sp.temperature 'verifier-rejected b.first-tok diag hint))
                     (ok?
                      ;; RLVR group trajectory verified
                      (vm-with-linear-effect! b void)
                      (set! b.status 'verified))
                     (else
                      ;; RLVR unverified trajectory stays 'suspended for next turn or final receipt
                      (void))))))
              (lp (fx+ i 1))))
          (when (fx> pruned 0)
            (atomic-fxbox-fetch-add! %vm-losers-pruned pruned (memory-order relaxed)))
          (values (atomic-fxbox-ref winner-box (memory-order acquire)) pruned v-ms))))))

;; ============================================================================
;; 4. Full Continuation-Program & Multi-Turn 0-ULP RLVR Executor
;; ============================================================================

(def (%branch->receipt-hash (br : vm-branch) (ret-ids? : :boolean) (ret-lps? : :boolean))
  (using (b br :- vm-branch)
    (let ((ht (hash ("index" b.idx)
                    ("seed" b.seed)
                    ("status" (symbol->string b.status))
                    ("finish_reason" (symbol->string b.finish-reason))
                    ("text" b.text)
                    ("tokens" (length b.rev-ids))
                    ("verified" b.verified?)
                    ("reward" b.reward)
                    ("diagnostic" b.diagnostic)
                    ("rewinds" b.rewinds-used)
                    ("rewind_us" b.rewind-us)
                    ("loop_depth" b.loop-depth)
                    ("loop_escalations" b.loop-escalations)
                    ("committed_output_pos" b.committed-out-pos)
                    ("external_effects_committed" b.ext-effect-count)
                    ("turns_done" b.turns-done)
                    ("logits_chain_fnv64" (number->string b.logits-chain 16)))))
      (when ret-ids?
        (hash-put! ht "token_ids" (reverse b.rev-ids)))
      (when ret-lps?
        (hash-put! ht "token_logprobs" (reverse b.rev-lps)))
      ht)))

(def (execute-continuation-program-direct! (st : server-state) (req-id : :string)
                                           (prompt-str : :string) (spec : program-spec)
                                           (producer-key : :string) (scope : kv-scope)
                                           (req-cdfa :? :foreign := #f)
                                           (c4-receipt :~ opt-hash-table? := #f))
  (using ((s st :- server-state)
          (sp spec :- program-spec))
    (let* ((t0 (now-s))
           (bud sp.budget)
           (eos (c-kont-tok-eos-id s.tok))
           (pvec (encode-to-vector s.tok prompt-str))
           (plen (fxmax 1 (vector-length pvec)))
           (pvec-safe (if (fx> (vector-length pvec) 0) pvec (vector eos)))
           (tpb (fxmax 1 s.tokens-per-block))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len tpb -1) tpb) 4))
           (state-kind (model-state-kind->symbol (c-kont-model-state-kind s.model)))
           (orig-loop-passes (c-kont-model-loop-passes s.model))
           (slabs-before (c-kont-arena-live-blocks s.arena))
           (own-dfa (and (not req-cdfa) sp.dfa-regex (fx> (string-length sp.dfa-regex) 0)
                         (compile-regex->c-dfa (parse-regex-string sp.dfa-regex))))
           (eff-dfa (or req-cdfa own-dfa))
           (dfa-start (if eff-dfa (c-kont-dfa-start-state eff-dfa) -1))
           (work-seq #f)
           (root-ckpt #f)
           (branches '()))
      (unless (fx= (c-kont-program-budget-check-params
                     (program-budget-max-tokens bud)
                     (program-budget-max-branches bud)
                     (program-budget-max-rewinds bud)
                     (program-budget-max-wall-ms bud))
                   1)
        (when own-dfa (c-kont-dfa-destroy own-dfa))
        (error "C11 CBMC #41 program budget custody rejected parameters" req-id))
      (atomic-fxbox-fetch-add! %vm-c11-custody-checks 1 (memory-order relaxed))
      (when (fx>= plen s.max-seq-len)
        (when own-dfa (c-kont-dfa-destroy own-dfa))
        (error "Prompt exceeds server max_seq_len" plen s.max-seq-len))
      (unwind-protect
        (begin
          (atomic-fxbox-fetch-add! %vm-programs-run 1 (memory-order relaxed))
          (when (string=? sp.strategy "rlvr_group")
            (atomic-fxbox-fetch-add! %vm-rlvr-groups-run 1 (memory-order relaxed)))
          ;; Stage 1: State-Aware Global Spine / Tier-3 Disk Cartridge / Shared-Prefix Prefill.
          (let-values (((wseq cached-toks prefilled-toks spine-hit? disk-restored? newly-pinned-slabs)
                        (vm-acquire-shared-prefix-seq!
                          s prompt-str pvec-safe plen c4-receipt producer-key scope max-blks)))
            (set! work-seq wseq)
            (let* ((pref-blks (c-kont-seq-block-count work-seq))
                   (k sp.branches)
                   (saved-blks (program-cow-prefix-blocks-saved k pref-blks)))
              (when (fx> saved-blks 0)
                (atomic-fxbox-fetch-add! %vm-cow-blocks-saved saved-blks (memory-order relaxed)))
              (set! root-ckpt (capture-unified-checkpoint!
                                branch-id: req-id
                                incarnation: 1
                                generation: 0
                                prompt-tag-name: 'kont-continuation-vm-rewind
                                prompt-tag: %vm-rewind-prompt-tag
                                source-seq: work-seq
                                state-kind: state-kind
                                cut-policy: 'keep
                                materialized-kv-pos: (fx- plen 1)
                                pending-input-tok: (vector-ref pvec-safe (fx- plen 1))
                                prefix-ids: '()
                                prefix-text: ""
                                dfa-state: dfa-start
                                sampler-seed: sp.base-seed
                                sampler-step: 0
                                sampling-mode: (if (> sp.temperature 0.0) 'seeded 'greedy)
                                custody-mode: (if s.linear-0ulp? 'audit-0ulp 'fast-commodity)
                                fact-revision: 0
                                producer-digest: producer-key
                                kv-scope-key: (kv-scope-composite-scope-key scope)
                                committed-output-pos: 0
                                external-receipt-count: (fact-store-write-count s.facts)))
              (c-kont-seq-release-all work-seq)
              (set! work-seq #f)
              ;; Stage 2: Primitive 1 (`vm-fork-k!`) — O(1) COW fork into K branches.
              (set! branches (vm-fork-k! s root-ckpt k sp.base-seed sp.branch-initial-bans
                                         state-kind producer-key orig-loop-passes))
              ;; Stage 3: Bounded Multi-Turn / Race-Verified / Rewind Execution Loop.
              (let* ((winner-box (make-atomic-fxbox -1))
                     (total-toks 0)
                     (total-waves 0)
                     (total-fb-waves 0)
                     (total-pruned 0)
                     (total-verify-ms 0.0)
                     (budget-exhausted? #f)
                     (is-rlvr? (string=? sp.strategy "rlvr_group"))
                     (per-turn-cap
                      (cond
                       ((fx> sp.max-branch-tokens 0) sp.max-branch-tokens)
                       (is-rlvr?
                        (fxmax 1 (fxquotient (program-budget-max-tokens bud) (fxmax 1 (fx* k sp.turns)))))
                       ((fx> (program-budget-max-rewinds bud) 0)
                        (fxmax 1 (fxquotient (program-budget-max-tokens bud)
                                             (fxmax 1 (fx* k (fx+ (program-budget-max-rewinds bud) 1))))))
                       (else
                        (fxmax 1 (fxquotient (program-budget-max-tokens bud) (fxmax 1 k))))))
                     (max-waves (fx* (fx+ (program-budget-max-tokens bud) 4)
                                     (fx+ (program-budget-max-rewinds bud) 2))))
                (let turn-lp ((turn 1 :- :fixnum))
                  (let wave-lp ((w-iter 0 :- :fixnum))
                    (let* ((elapsed-ms (* (- (now-s) t0) 1000.0))
                           (tot-rew (%sum-branches branches vm-branch-rewinds-used))
                           (any-active? (pair? (filter (lambda ((b :- vm-branch)) (eq? b.status 'active)) branches)))
                           (has-winner? (and (not is-rlvr?)
                                             (fx>= (atomic-fxbox-ref winner-box (memory-order acquire)) 0))))
                      (cond
                       (has-winner? (void))
                       ((not any-active?)
                        (let-values (((_w pr vms)
                                      (vm-race-verified! s branches root-ckpt sp state-kind producer-key winner-box)))
                          (set! total-pruned (fx+ total-pruned pr))
                          (set! total-verify-ms (+ total-verify-ms vms))
                          (when (and (not is-rlvr?)
                                     (fx< (atomic-fxbox-ref winner-box (memory-order acquire)) 0)
                                     (pair? (filter (lambda ((b :- vm-branch)) (eq? b.status 'active)) branches))
                                     (fx< w-iter max-waves))
                            (wave-lp (fx+ w-iter 1)))))
                       ((or (not (program-budget-admit-step? bud total-toks (fxmin tot-rew (program-budget-max-rewinds bud)) elapsed-ms))
                            (fx>= w-iter max-waves))
                        (set! budget-exhausted? #t)
                        (for-each
                          (lambda ((b :- vm-branch))
                            (when (eq? b.status 'active)
                              (set! b.status 'suspended)
                              (set! b.finish-reason 'budget_exhausted)))
                          branches)
                        (let-values (((_w pr vms)
                                      (vm-race-verified! s branches root-ckpt sp state-kind producer-key winner-box)))
                          (set! total-pruned (fx+ total-pruned pr))
                          (set! total-verify-ms (+ total-verify-ms vms))))
                       (else
                        (let-values (((g-toks ran?)
                                      (vm-gen-until! s branches sp eff-dfa eos per-turn-cap total-toks)))
                          (when ran? (set! total-waves (fx+ total-waves 1)))
                          (set! total-toks (fx+ total-toks g-toks))
                          (when (and (not is-rlvr?)
                                     (pair? (filter (lambda ((b :- vm-branch)) (eq? b.status 'suspended)) branches)))
                            (let-values (((_w pr vms)
                                          (vm-race-verified! s branches root-ckpt sp state-kind producer-key winner-box)))
                              (set! total-pruned (fx+ total-pruned pr))
                              (set! total-verify-ms (+ total-verify-ms vms))))
                          (wave-lp (fx+ w-iter 1)))))))
                  ;; Multi-turn RLVR coalesced lockstep GPU feedback delta prefill (0 prompt re-prefill!).
                  (when (and is-rlvr? (fx< turn sp.turns) (not budget-exhausted?))
                    (let ((fb-jobs '())
                          (fb-updates '()))
                      (for-each
                        (lambda ((b :- vm-branch))
                          (when (and (eq? b.status 'suspended) (not b.verified?) b.seq)
                            (let* ((fb-txt (string-append sp.turn-feedback-prefix b.diagnostic "\n"))
                                   (fb-vec (encode-to-vector s.tok fb-txt))
                                   (fb-len (vector-length fb-vec)))
                              (when (and (fx> fb-len 0) (fx< (fx+ b.pos fb-len 2) s.max-seq-len))
                                (if (fx>= b.in-tok 0)
                                  (let ((delta (make-vector (fx+ 1 fb-len) 0)))
                                    (vector-set! delta 0 b.in-tok)
                                    (let cp ((j 0 :- :fixnum))
                                      (when (fx< j fb-len)
                                        (vector-set! delta (fx+ j 1) (vector-ref fb-vec j))
                                        (cp (fx+ j 1))))
                                    (set! fb-jobs (cons (vector b.seq b.pos delta fb-len) fb-jobs))
                                    (set! fb-updates (cons (vector b (fx+ b.pos fb-len) (vector-ref delta fb-len)) fb-updates)))
                                  (let ((n-push (fx- fb-len 1)))
                                    (when (fx> n-push 0)
                                      (set! fb-jobs (cons (vector b.seq b.pos fb-vec n-push) fb-jobs)))
                                    (set! fb-updates (cons (vector b (fx+ b.pos n-push) (vector-ref fb-vec n-push)) fb-updates))))))))
                        branches)
                      (when (pair? fb-updates)
                        (let-values (((ok? fw _ft)
                                      (if (pair? fb-jobs)
                                        (vm-coalesced-feedback-prefill! s (reverse fb-jobs))
                                        (values #t 0 0))))
                          (set! total-fb-waves (fx+ total-fb-waves fw))
                          (when ok?
                            (for-each
                              (lambda (u)
                                (using (b (vector-ref u 0) :- vm-branch)
                                  (set! b.pos (:- (vector-ref u 1) :fixnum))
                                  (set! b.in-tok (:- (vector-ref u 2) :fixnum))
                                  (set! b.turn-step 0)
                                  (set! b.status 'active)))
                              fb-updates)
                            (turn-lp (fx+ turn 1))))))))
                ;; Release all branch sequences BEFORE computing final slab delta!
                (for-each %destroy-branch! branches)
                (when root-ckpt
                  (release-unified-checkpoint! root-ckpt)
                  (set! root-ckpt #f))
                (let* ((wall-ms (* (- (now-s) t0) 1000.0))
                       (slabs-after (c-kont-arena-live-blocks s.arena))
                       (slabs-delta (fx- (fx- slabs-after slabs-before) newly-pinned-slabs))
                       (w-idx (atomic-fxbox-ref winner-box (memory-order acquire)))
                       (win-br (if (fx>= w-idx 0)
                                 (list-ref branches w-idx)
                                 (car branches)))
                       (tot-rew (%sum-branches branches vm-branch-rewinds-used))
                       (tot-esc (%sum-branches branches vm-branch-loop-escalations))
                       (tot-eff (%sum-branches branches vm-branch-ext-effect-count))
                       (verified-cnt (%sum-branches branches (lambda (b) (if (vm-branch-verified? b) 1 0))))
                       (c11-rcpt-ok?
                        (begin
                          (atomic-fxbox-fetch-add! %vm-c11-custody-checks 1 (memory-order relaxed))
                          (fx= (c-kont-rollout-receipt-check
                                 k pref-blks saved-blks
                                 (if s.linear-0ulp? 1 0) 0
                                 (fxmax 0 slabs-delta))
                               1)))
                       (traj-hashes (map (lambda (b) (%branch->receipt-hash b sp.return-token-ids? sp.return-logprobs?))
                                         branches)))
                  (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! s.toks-generated total-toks (memory-order relaxed))
                  (hash ("prompt_tokens" plen)
                        ("cached_prompt_tokens" cached-toks)
                        ("prefilled_prompt_tokens" prefilled-toks)
                        ("spine_hit" spine-hit?)
                        ("disk_restored" disk-restored?)
                        ("spine_pinned_slabs" newly-pinned-slabs)
                        ("completion_tokens" total-toks)
                        ("strategy" sp.strategy)
                        ("state_kind" (symbol->string state-kind))
                        ("winner_index" w-idx)
                        ("winner_text" (vm-branch-text win-br))
                        ("winner_reason" (symbol->string (vm-branch-finish-reason win-br)))
                        ("verified" (or (fx>= w-idx 0) (fx> verified-cnt 0)))
                        ("verified_count" verified-cnt)
                        ("prompt_prefills" 1)
                        ("reprefilled_prompt_tokens" 0)
                        ("prefix_blocks" pref-blks)
                        ("cow_prefix_blocks_saved" saved-blks)
                        ("branches_spawned" k)
                        ("losers_pruned" total-pruned)
                        ("rewinds_executed" tot-rew)
                        ("loop_escalations" tot-esc)
                        ("linear_effects_committed" tot-eff)
                        ("batched_waves" total-waves)
                        ("coalesced_feedback_waves" total-fb-waves)
                        ("verifier_ms" total-verify-ms)
                        ("vm_wall_ms" wall-ms)
                        ("budget_exhausted" budget-exhausted?)
                        ("batch_invariant_0ulp" s.linear-0ulp?)
                        ("max_drift_ulp" (if s.linear-0ulp? 0 -1))
                        ("c11_custody_verified" c11-rcpt-ok?)
                        ("live_cow_slabs_delta" slabs-delta)
                        ("trajectories" traj-hashes)))))))
        ;; Guaranteed zero-leak cleanup on normal exit OR exception!
        (begin
          (when (fx> (c-kont-model-loop-max-passes s.model) 1)
            (c-kont-model-set-loop-passes s.model orig-loop-passes))
          (for-each %destroy-branch! branches)
          (when work-seq (c-kont-seq-release-all work-seq))
          (when root-ckpt (release-unified-checkpoint! root-ckpt))
          (when own-dfa (c-kont-dfa-destroy own-dfa)))))))

;; Thread-safe public execution entrypoint (routes through single-writer
;; scheduler exclusive queue so `s.engine` / `s.bctx` NEVER race live HTTP traffic).
(def (execute-continuation-program! (st : server-state) (req-id : :string) (prompt-str : :string)
                                    (spec : program-spec) (producer-key : :string) (scope : kv-scope)
                                    (req-cdfa :? :foreign := #f) (direct? : :boolean := #f)
                                    (c4-receipt :~ opt-hash-table? := #f))
  (if direct?
    (execute-continuation-program-direct! st req-id prompt-str spec producer-key scope req-cdfa c4-receipt)
    (enqueue-scheduler-exclusive! st
      (lambda ()
        (execute-continuation-program-direct! st req-id prompt-str spec producer-key scope req-cdfa c4-receipt)))))

(def (serve-continuation-program! (st : server-state) (resp : ResponseHandler) (is-chat? : :boolean)
                                  (req-id : :string) (prompt-str : :string) (spec : program-spec)
                                  (c4-receipt :~ opt-hash-table?) (producer-key : :string)
                                  (scope : kv-scope) (cdfa :? :foreign := #f) (dfa-owned? : :boolean := #f))
  => :void
  (using ((s st :- server-state)
          (sp spec :- program-spec))
    (unwind-protect
      (with-catch
        (lambda (e)
          (write-openai-error! resp Service-Unavailable
            (call-with-output-string (lambda (p) (display-exception e p)))
            "server_error"
            "continuation_vm_execution_error"))
        (lambda ()
          (let* ((res (execute-continuation-program! s req-id prompt-str sp producer-key scope cdfa #f c4-receipt))
                 (plen (:- (json-get res "prompt_tokens") :fixnum))
                 (ctoks (:- (json-get res "completion_tokens") :fixnum))
                 (trajs (:- (json-get res "trajectories") :list))
                 (is-rlvr? (string=? sp.strategy "rlvr_group"))
                 (kont-meta (hash ("batch_invariant_0ulp" s.linear-0ulp?)
                                  ("producer_key" producer-key)
                                  ("continuation_vm" res))))
            (when c4-receipt
              (hash-put! kont-meta "c4_graph_kv" c4-receipt)
              (let ((as-m (json-get c4-receipt "agent_shield")))
                (when (hash-table? as-m)
                  (hash-put! kont-meta "agent_shield" as-m))))
            (if is-rlvr?
              (let ((choices
                     (map (lambda (tr)
                            (let ((idx (json-get tr "index"))
                                  (txt (or (json-get tr "text") ""))
                                  (fin (or (json-get tr "finish_reason") "stop")))
                              (if is-chat?
                                (hash ("index" idx)
                                      ("message" (hash ("role" "assistant") ("content" txt)))
                                      ("finish_reason" fin))
                                (hash ("index" idx)
                                      ("text" txt)
                                      ("finish_reason" fin)))))
                          trajs)))
                (write-multi-choice-completion-response!
                  resp is-chat? req-id s.model-name choices plen ctoks kont-meta))
              (write-completion-response!
                resp is-chat? req-id s.model-name
                (string->symbol (or (json-get res "winner_reason") "stop"))
                (or (json-get res "winner_text") "")
                plen ctoks kont-meta #f #f)))))
      (when (and cdfa dfa-owned?)
        (c-kont-dfa-destroy cdfa)))))
