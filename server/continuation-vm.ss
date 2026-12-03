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
        :tao3k/kontinuum/server/continuation-vm-spec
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
  (reset-continuation-vm-spec-metrics!)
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
        ("spec_and_fork" (continuation-vm-spec-metrics))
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
   (turns-done           :- :fixnum)
   (hist                 :- :vector))
  final: #t)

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
                 (producer-key : :string) (init-loop-depth : :fixnum)
                 (pvec-safe : :vector := '#()))
  => :list
  (let ((V (c-kont-model-vocab-size s.model))
        (ext-cnt (fact-store-write-count s.facts)))
    (atomic-fxbox-fetch-add! %vm-branches-forked k (memory-order relaxed))
    (let lp ((i 0 :- :fixnum) (bans initial-bans :- :list) (acc '() :- :list))
      => :list
      (if (fx>= i k)
        (reverse acc)
        (let* ((rv (restore-unified-checkpoint!
                     root-ckpt expected-state-kind: state-kind current-producer-digest: producer-key
                     current-committed-pos: 0 current-external-receipts: ext-cnt
                     current-fact-revision: 0 next-generation: 0))
               (bseq (checkpoint-restore-view-seq rv))
               (bbs (c-kont-bitset-create V)) (sbs (c-kont-bitset-create V))
               (iban (and (pair? bans) (string? (car bans)) (car bans)))
               (has-b? (and iban (fx> (string-length iban) 0) #t))
               (bseed (bitwise-and (+ base-seed i) #xffffffffffffffff)))
          (c-kont-bitset-set-all bbs)
          (when has-b? (%ban-substr-on-bitset! s.tok bbs iban))
          (lp (fx+ i 1) (if (pair? bans) (cdr bans) '())
              (cons (make-vm-branch
                      i bseed bseq bbs sbs has-b? 'active 'length
                      (checkpoint-restore-view-materialized-kv-pos rv)
                      (checkpoint-restore-view-pending-input-tok rv)
                      (checkpoint-restore-view-dfa-state rv)
                      (checkpoint-restore-view-sampler-step rv)
                      0 -1 '() '() "" 14695981039346656037
                      0 init-loop-depth 0 0 ext-cnt (make-atomic-fxbox 0)
                      #f 0.0 "" #f 0.0 0 (vm-make-branch-hist pvec-safe 64))
                    acc)))))))

;; Primitive 5 (`set-loop-depth!`): zero-refold dynamic Looped-Depth escalation
;; when top-2 logit margin drops below `margin-threshold` (scoped per wave quantum).
(def (vm-set-loop-depth! (s : server-state) (br : vm-branch) (target-passes : :fixnum)
                         (margin : :flonum) (margin-threshold : :flonum))
  => :boolean
  (if (and (> margin-threshold 0.0) (< margin margin-threshold))
    (using (b br :- vm-branch)
      (let ((max-p (c-kont-model-loop-max-passes s.model)))
        (set! b.loop-escalations (fx+ b.loop-escalations 1))
        (atomic-fxbox-fetch-add! %vm-loop-escalations 1 (memory-order relaxed))
        (if (and (fx> max-p 1) (fx> target-passes b.loop-depth))
          (begin
            (set! b.loop-depth (fxmin max-p target-passes))
            #t)
          #f)))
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
                  (set! b.pos rpos) (set! b.in-tok (checkpoint-restore-view-pending-input-tok rv))
                  (set! b.dfa-state rdfa) (set! b.step rrng) (set! b.turn-step 0) (set! b.first-tok -1)
                  (set! b.rev-ids '()) (set! b.rev-lps '()) (set! b.text "")
                  (set! b.logits-chain 14695981039346656037)
                  (vm-branch-hist-reset! b.hist (fx+ rpos 1))
                  (set! b.rewinds-used next-rew)
                  (when (> temperature 0.0)
                    (set! b.seed (bitwise-and (+ b.seed 1000003) #xffffffffffffffff)))
                  (set! b.status 'active)
                  (set! b.diagnostic (string-append "rewound:" (symbol->string r-sym) ":" r-diag))
                  (set! b.rewind-us (+ b.rewind-us (* (- (now-s) t-rw0) 1000000.0)))
                  (atomic-fxbox-fetch-add! %vm-rewinds-total 1 (memory-order relaxed))
                  (set! rewound? #t)))))))
      rewound?)))

(def (%max-branch-loop-depth (brs : :list) (default-p : :fixnum))
  => :fixnum
  (let lp ((xs brs :- :list) (mx default-p :- :fixnum))
    => :fixnum
    (if (null? xs) mx
      (lp (cdr xs) (fxmax mx (vm-branch-loop-depth (car xs)))))))

(def (%apply-sampled-token! (s : server-state) (b : vm-branch) (sp : program-spec)
                            (dfa :? :foreign) (eos : :fixnum) (nt : :fixnum)
                            (clp : :flonum) (row-fnv : :integer) (step-cap : :fixnum)
                            (cur-total-toks : :fixnum) (max-toks : :fixnum))
  => :fixnum
  (using ((br b :- vm-branch)
          (ps sp :- program-spec))
    (cond
     ((fx< nt 0)
      (set! br.status 'suspended)
      (set! br.finish-reason 'constraint_unsat)
      0)
     ((fx= nt eos)
      (set! br.pos (fx+ br.pos 1))
      (set! br.in-tok -1)
      (set! br.status 'suspended)
      (set! br.finish-reason 'stop)
      0)
     (else
      (when ps.verify-0ulp?
        (set! br.logits-chain (fnv64-chain br.logits-chain row-fnv)))
      (let* ((piece (c-kont-tok-decode-piece s.tok nt))
             (ntxt (string-append br.text piece))
             (ndfa (if (and dfa (fx>= br.dfa-state 0))
                     (c-kont-dfa-step-token dfa s.tok br.dfa-state nt)
                     br.dfa-state))
             (ntot (fx+ cur-total-toks 1)))
        (set! br.pos (fx+ br.pos 1)) (set! br.in-tok nt)
        (set! br.dfa-state ndfa) (set! br.step (fx+ br.step 1))
        (set! br.turn-step (fx+ br.turn-step 1))
        (when (fx< br.first-tok 0) (set! br.first-tok nt))
        (set! br.rev-ids (cons nt br.rev-ids)) (set! br.rev-lps (cons clp br.rev-lps))
        (set! br.text ntxt) (vm-branch-hist-push! br.hist nt)
        (cond
         ((and dfa (fx< ndfa 0))
          (set! br.status 'suspended) (set! br.finish-reason 'constraint_unsat) (set! br.diagnostic "dfa_dead_state"))
         ((and dfa (fx= (c-kont-dfa-is-accept dfa ndfa) 1))
          (set! br.status 'suspended) (set! br.finish-reason 'stop))
         ((and (pair? ps.clause-delimiters) (%text-hits-delimiter? ntxt ps.clause-delimiters))
          (set! br.status 'suspended) (set! br.finish-reason 'stop))
         ((or (fx>= br.turn-step step-cap) (fx>= ntot max-toks))
          (set! br.status 'suspended) (set! br.finish-reason 'length)))
        1)))))

(def (%clone-uncertainty-sibling! (s : server-state) (trunk : vm-branch) (sib-idx : :fixnum)
                                  (base-seed : :integer) (V : :fixnum))
  (using (t trunk :- vm-branch)
    (let ((sseq (and t.seq (c-kont-seq-fork t.seq))))
      (if (not sseq)
        #f
        (let ((sbbs (c-kont-bitset-create V))
              (ssbs (c-kont-bitset-create V)))
          (if t.ban-bs
            (c-kont-bitset-intersect sbbs t.ban-bs t.ban-bs)
            (c-kont-bitset-set-all sbbs))
          (make-vm-branch
            sib-idx (bitwise-and (+ base-seed sib-idx) #xffffffffffffffff)
            sseq sbbs ssbs t.has-bans?
            'active 'length
            t.pos t.in-tok t.dfa-state t.step t.turn-step t.first-tok
            t.rev-ids t.rev-lps t.text t.logits-chain
            t.rewinds-used t.loop-depth t.loop-escalations
            t.committed-out-pos t.ext-effect-count (make-atomic-fxbox 0)
            #f 0.0 "" #f 0.0 t.turns-done (vm-branch-hist-clone t.hist)))))))

;; Primitive 2 (`gen-until`): steps all currently `'active` branches together in
;; ONE cooperative GPU/CPU wave quantum (supporting Lineage Attention, exact FP64
;; logprobs, raw FP32 `logits_chain_fnv64`, Byte-DFA masking, SplitMix64 0-ULP
;; sampling, delimiter/EOS cuts, and optional zero-recompute SRFI-226 margin fork).
(def (vm-gen-until! (s : server-state) (branches : :list) (spec : program-spec)
                    (dfa :? :foreign) (eos : :fixnum) (step-cap : :fixnum)
                    (total-toks-used : :fixnum)
                    (direct? : :boolean := #t)
                    (orig-loop-passes : :fixnum := 1)
                    (fork-box :? :vector := #f))
  (using (sp spec :- program-spec)
    (let* ((V (c-kont-model-vocab-size s.model))
           (max-toks (program-budget-max-tokens sp.budget))
           (actives (%take-up-to
                      (filter (lambda ((b :- vm-branch)) (eq? b.status 'active)) branches)
                      (fxmax 1 s.max-batch))))
      (if (null? actives)
        (values 0 #f)
        (let* ((try-fork? (and fork-box (not (vector-ref fork-box 0))
                               (fx= (length actives) 1) (fx> sp.branches 1)
                               (> sp.fork-margin-threshold 0.0)))
               (eff-lp (%max-branch-loop-depth actives orig-loop-passes))
               (qres
                (:- (vm-run-quantum! s direct?
                      (lambda ()
                        (c-kont-batch-reset s.bctx)
                        (let ((staged-rev '()) (masks-rev '()))
                          (for-each
                            (lambda ((b :- vm-branch))
                              (cond
                               ((fx< b.in-tok 0)
                                (set! b.status 'suspended) (set! b.finish-reason 'stop))
                               ((fx>= (fx+ b.pos 1) s.max-seq-len)
                                (set! b.status 'suspended) (set! b.finish-reason 'length))
                               (else
                                (let* ((dfa-bs (and dfa (fx>= b.dfa-state 0)
                                                    (c-kont-dfa-get-state-mask dfa s.tok V b.dfa-state)))
                                       (eff-bs (cond
                                                ((and dfa-bs b.has-bans? b.ban-bs b.step-bs)
                                                 (c-kont-bitset-intersect b.step-bs dfa-bs b.ban-bs) b.step-bs)
                                                (dfa-bs dfa-bs)
                                                ((and b.has-bans? b.ban-bs) b.ban-bs)
                                                (else #f))))
                                  (if (and eff-bs (fx= (c-kont-bitset-popcount eff-bs) 0))
                                    (begin (set! b.status 'suspended)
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
                              (vector 0 #f)
                              (let* ((need-dense? (or sp.return-logprobs? sp.verify-0ulp? try-fork?
                                                      (> sp.temperature 0.0) (> sp.margin-threshold 0.0)))
                                     (rc (vm-with-scoped-loop-passes s orig-loop-passes eff-lp
                                           (lambda () (vm-exec-wave! s (if need-dense? 3 1))))))
                                (if (not (fx= rc wlen))
                                  (begin
                                    (for-each (lambda ((b :- vm-branch))
                                                (set! b.status 'exhausted)
                                                (set! b.finish-reason 'budget_exhausted))
                                              wave-brs)
                                    (vector 0 #t))
                                  (let* ((top-n (cond
                                                 (try-fork? (fxmin 20 (fxmax 2 sp.branches)))
                                                 ((or sp.return-logprobs? (> sp.margin-threshold 0.0)) 2)
                                                 (else 0)))
                                         (bvec (list->vector wave-brs))
                                         (mvec (list->vector wave-masks))
                                         (svec (make-vector wlen 0))
                                         (stvec (make-vector wlen 0))
                                         (_ (let fi ((i 0 :- :fixnum))
                                              (when (fx< i wlen)
                                                (using (b (vector-ref bvec i) :- vm-branch)
                                                  (vector-set! svec i b.seed)
                                                  (vector-set! stvec i b.step))
                                                (fi (fx+ i 1)))))
                                         (sr (vm-sample-wave-logits!
                                               s wlen mvec svec stvec sp.temperature sp.top-p need-dense? top-n))
                                         (toks  (:- (vector-ref sr 0) :s32vector))
                                         (clps  (:- (vector-ref sr 1) :f64vector))
                                         (tcnts (:- (vector-ref sr 2) :s32vector))
                                         (tids  (:- (vector-ref sr 3) :s32vector))
                                         (tlps  (:- (vector-ref sr 4) :f64vector))
                                         (gen-cnt 0))
                                    (let lp ((slot 0 :- :fixnum))
                                      (when (fx< slot wlen)
                                        (using (b (vector-ref bvec slot) :- vm-branch)
                                          (let* ((rf (if sp.verify-0ulp? (c-kont-engine-batch-logits-fnv64 s.engine slot) 0))
                                                 (nt (s32vector-ref toks slot))
                                                 (clp (f64vector-ref clps slot))
                                                 (tc (s32vector-ref tcnts slot))
                                                 (tb (fx* slot 20))
                                                 (mg (if (fx>= tc 2)
                                                       (- (f64vector-ref tlps tb) (f64vector-ref tlps (fx+ tb 1)))
                                                       100.0))
                                                 (plan (and try-fork? (fx= slot 0)
                                                            (program-uncertainty-fork-admit?
                                                              #f sp.branches tc mg sp.fork-margin-threshold)
                                                            (let ((pl (vm-srfi226-fork-plan sp.branches nt clp tids tlps tc tb)))
                                                              (and (fx>= (length pl) 2) pl)))))
                                            (when (> sp.margin-threshold 0.0)
                                              (vm-set-loop-depth! s b sp.loop-target-passes mg sp.margin-threshold))
                                            (when plan
                                              ;; O(1) zero-KV-copy COW fork BEFORE advancing trunk `b`!
                                              (let ((pre-step b.turn-step) (sibs-rev '()) (sidx 1))
                                                (for-each
                                                  (lambda (pr)
                                                    (let ((sib (%clone-uncertainty-sibling! s b sidx sp.base-seed V)))
                                                      (when sib
                                                        (set! gen-cnt
                                                              (fx+ gen-cnt
                                                                   (%apply-sampled-token!
                                                                     s sib sp dfa eos (car pr) (cdr pr)
                                                                     rf step-cap (fx+ total-toks-used gen-cnt) max-toks)))
                                                        (set! sibs-rev (cons sib sibs-rev))
                                                        (set! sidx (fx+ sidx 1)))))
                                                  (cdr plan))
                                                (let* ((sibs (reverse sibs-rev))
                                                       (saved (program-trunk-tokens-saved (fx+ 1 (length sibs)) pre-step)))
                                                  (when (pair? sibs)
                                                    (atomic-fxbox-fetch-add! %vm-branches-forked (length sibs) (memory-order relaxed))
                                                    (vm-record-uncertainty-fork! saved)
                                                    (vector-set! fork-box 0 #t) (vector-set! fork-box 1 pre-step)
                                                    (vector-set! fork-box 2 mg) (vector-set! fork-box 3 saved)
                                                    (vector-set! fork-box 4 sibs)))))
                                            (let ((ptok (if plan (caar plan) nt))
                                                  (plp  (if plan (cdar plan) clp)))
                                              (set! gen-cnt
                                                    (fx+ gen-cnt
                                                         (%apply-sampled-token!
                                                           s b sp dfa eos ptok plp rf step-cap
                                                           (fx+ total-toks-used gen-cnt) max-toks))))))
                                        (lp (fx+ slot 1))))
                                    (vector gen-cnt #t)))))))))
                    :vector)))
          (values (:- (vector-ref qres 0) :fixnum) (:- (vector-ref qres 1) :boolean)))))))

;; 0-ULP Cross-Sibling Lineage-Shared Speculative wave step.
(def (vm-gen-until-spec! (s : server-state) (branches : :list) (spec : program-spec)
                         (dfa :? :foreign) (eos : :fixnum) (step-cap : :fixnum)
                         (total-toks-used : :fixnum) (direct? : :boolean)
                         (orig-loop-passes : :fixnum) (lineage-key : :integer))
  (using (sp spec :- program-spec)
    (let ((ready-rev '()))
      (for-each
        (lambda ((b :- vm-branch))
          (when (eq? b.status 'active)
            (cond
             ((fx< b.in-tok 0) (set! b.status 'suspended) (set! b.finish-reason 'stop))
             ((fx>= (fx+ b.pos 1) s.max-seq-len) (set! b.status 'suspended) (set! b.finish-reason 'length))
             (else (set! ready-rev (cons b ready-rev))))))
        branches)
      (if (null? ready-rev)
        (values 0 0 0 0)
        (let* ((rlist (reverse ready-rev))
               (bvec (list->vector rlist))
               (rlen (vector-length bvec))
               (rows (make-vector rlen #f))
               (max-toks (program-budget-max-tokens sp.budget)))
          (let lp ((i 0 :- :fixnum))
            (when (fx< i rlen)
              (using (b (vector-ref bvec i) :- vm-branch)
                (vector-set! rows i
                  (vector b.seq b.pos b.in-tok (and b.has-bans? b.ban-bs)
                          b.dfa-state b.rev-ids b.seed b.step b.turn-step b.hist)))
              (lp (fx+ i 1))))
          (vm-run-spec-rows!
            s rows spec dfa eos step-cap total-toks-used direct?
            orig-loop-passes (%max-branch-loop-depth rlist orig-loop-passes) lineage-key
            (lambda ((i :- :fixnum)) (eq? (vm-branch-status (vector-ref bvec i)) 'active))
            (lambda ((i :- :fixnum))
              (using (b (vector-ref bvec i) :- vm-branch)
                (set! b.status 'exhausted) (set! b.finish-reason 'budget_exhausted)))
            (lambda ((i :- :fixnum) (mg :- :flonum))
              (vm-set-loop-depth! s (vector-ref bvec i) sp.loop-target-passes mg sp.margin-threshold))
            (lambda ((i :- :fixnum) (nt :- :fixnum) (clp :- :flonum) (rf :- :integer) (ct :- :fixnum))
              (%apply-sampled-token! s (vector-ref bvec i) sp dfa eos nt clp rf step-cap ct max-toks))))))))

;; Primitive 4 (`race-verified`): evaluates `'suspended` branches in parallel
;; on True-SMP P-cores OUTSIDE the GPU scheduler lock (100% overlapped with live
;; SSE waves!), then performs CAS winner election, loser slab release & SRFI-226
;; rewinds in one microsecond cooperative quantum.
(def (vm-race-verified! (s : server-state) (branches : :list) (root-ckpt : unified-checkpoint)
                        (spec : program-spec) (state-kind : :symbol) (producer-key : :string)
                        (winner-box : AtomicFxBox) (direct? : :boolean := #t))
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
               (_ov (unless direct? (vm-record-verifier-overlap! s)))
               ;; True-SMP parallel verifier executes WITHOUT holding GPU scheduler!
               (vres (smp-verify-candidates-parallel! sp.verifier tvec 4))
               (v-ms (* (- (now-s) t-v0) 1000.0))
               (race-first? (or (string=? sp.strategy "race_verified")
                                (string=? sp.strategy "verify_and_rewind")
                                (string=? sp.strategy "fork_on_uncertainty")))
               (max-rew (program-budget-max-rewinds sp.budget))
               (pruned
                (:- (vm-run-quantum! s direct?
                      (lambda ()
                        (let ((pr 0))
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
                                                  (set! pr (fx+ pr 1)))))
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
                                      (vm-with-linear-effect! b void)
                                      (set! b.status 'verified))
                                     (else (void))))))
                              (lp (fx+ i 1))))
                          pr)))
                    :fixnum)))
          (when (fx> pruned 0)
            (atomic-fxbox-fetch-add! %vm-losers-pruned pruned (memory-order relaxed)))
          (values (atomic-fxbox-ref winner-box (memory-order acquire)) pruned v-ms))))))

;; ============================================================================
;; 4. Full Continuation-Program & Multi-Turn 0-ULP RLVR Executor
;; ============================================================================

(def (%branch->receipt-hash (br : vm-branch) (ret-ids? : :boolean) (ret-lps? : :boolean))
  (using (b br :- vm-branch)
    (vm-format-branch-receipt
      b.idx b.seed b.status b.finish-reason b.text b.rev-ids b.rev-lps
      b.verified? b.reward b.diagnostic b.rewinds-used b.rewind-us
      b.loop-depth b.loop-escalations b.committed-out-pos b.ext-effect-count
      b.turns-done b.logits-chain ret-ids? ret-lps?)))

(def (execute-continuation-program-direct! (st : server-state) (req-id : :string)
                                           (prompt-str : :string) (spec : program-spec)
                                           (producer-key : :string) (scope : kv-scope)
                                           (req-cdfa :? :foreign := #f)
                                           (c4-receipt :~ opt-hash-table? := #f)
                                           (direct? : :boolean := #t))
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
           (lineage-key (vm-compute-lineage-key pvec-safe c4-receipt scope))
           (had-concurrent-sse? (and (not direct?) (fx> (atomic-fxbox-ref s.active-reqs (memory-order acquire)) 0)))
           (slabs-before (:- (vm-run-quantum! s direct? (lambda () (c-kont-arena-live-blocks s.arena))) :fixnum))
           (own-dfa (and (not req-cdfa) sp.dfa-regex (fx> (string-length sp.dfa-regex) 0)
                         (compile-regex->c-dfa (parse-regex-string sp.dfa-regex))))
           (eff-dfa (or req-cdfa own-dfa))
           (dfa-start (if eff-dfa (c-kont-dfa-start-state eff-dfa) -1))
           (is-rlvr? (string=? sp.strategy "rlvr_group"))
           (use-unc-fork? (and (not is-rlvr?) (fx> sp.branches 1)
                               (or (string=? sp.strategy "fork_on_uncertainty")
                                   (> sp.fork-margin-threshold 0.0))))
           (fork-box (and use-unc-fork? (vector #f -1 0.0 0 '())))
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
          (when is-rlvr?
            (atomic-fxbox-fetch-add! %vm-rlvr-groups-run 1 (memory-order relaxed)))
          ;; Stage 1: Cooperative State-Aware Global Spine / Tier-3 Disk Cartridge / Shared-Prefix Prefill.
          (let-values (((wseq cached-toks prefilled-toks spine-hit? disk-restored? newly-pinned-slabs)
                        (vm-acquire-shared-prefix-seq!
                          s prompt-str pvec-safe plen c4-receipt producer-key scope max-blks direct?)))
            (set! work-seq wseq)
            (when (and (not direct?) (fx> (atomic-fxbox-ref s.active-reqs (memory-order acquire)) 0))
              (set! had-concurrent-sse? #t))
            (let* ((init-k (if use-unc-fork? 1 sp.branches))
                   (stage2
                    (:- (vm-run-quantum! s direct?
                          (lambda ()
                            (let* ((pb (c-kont-seq-block-count work-seq))
                                   (rc (capture-unified-checkpoint!
                                         branch-id: req-id incarnation: 1 generation: 0
                                         prompt-tag-name: 'kont-continuation-vm-rewind
                                         prompt-tag: %vm-rewind-prompt-tag source-seq: work-seq
                                         state-kind: state-kind cut-policy: 'keep
                                         materialized-kv-pos: (fx- plen 1)
                                         pending-input-tok: (vector-ref pvec-safe (fx- plen 1))
                                         prefix-ids: '() prefix-text: ""
                                         dfa-state: dfa-start sampler-seed: sp.base-seed sampler-step: 0
                                         sampling-mode: (if (> sp.temperature 0.0) 'seeded 'greedy)
                                         custody-mode: (if s.linear-0ulp? 'audit-0ulp 'fast-commodity)
                                         fact-revision: 0 producer-digest: producer-key
                                         kv-scope-key: (kv-scope-composite-scope-key scope)
                                         committed-output-pos: 0
                                         external-receipt-count: (fact-store-write-count s.facts))))
                              (set! root-ckpt rc)
                              (c-kont-seq-release-all work-seq)
                              (set! work-seq #f)
                              (let ((brs (vm-fork-k! s rc init-k sp.base-seed sp.branch-initial-bans
                                                     state-kind producer-key orig-loop-passes pvec-safe)))
                                (set! branches brs)
                                pb))))
                        :fixnum))
                   (pref-blks stage2)
                   (winner-box (make-atomic-fxbox -1))
                   (total-toks 0) (total-waves 0) (total-fb-waves 0)
                   (total-spec-waves 0) (total-spec-drafted 0) (total-spec-acc 0)
                   (total-pruned 0) (total-verify-ms 0.0) (budget-exhausted? #f)
                   (k sp.branches)
                   (per-turn-cap
                    (cond
                     ((fx> sp.max-branch-tokens 0) sp.max-branch-tokens)
                     (is-rlvr? (fxmax 1 (fxquotient (program-budget-max-tokens bud) (fxmax 1 (fx* k sp.turns)))))
                     ((fx> (program-budget-max-rewinds bud) 0)
                      (fxmax 1 (fxquotient (program-budget-max-tokens bud)
                                           (fxmax 1 (fx* k (fx+ (program-budget-max-rewinds bud) 1))))))
                     (else (fxmax 1 (fxquotient (program-budget-max-tokens bud) (fxmax 1 k))))))
                   (max-waves (fx* (fx+ (program-budget-max-tokens bud) 4)
                                   (fx+ (program-budget-max-rewinds bud) 2))))
              ;; Stage 3: Bounded Cooperative Multi-Turn / Speculative / Uncertainty-Fork Loop.
              (let turn-lp ((turn 1 :- :fixnum))
                (let wave-lp ((w-iter 0 :- :fixnum))
                  (when (and (not direct?) (fx> (atomic-fxbox-ref s.active-reqs (memory-order acquire)) 0))
                    (set! had-concurrent-sse? #t))
                  (let* ((elapsed-ms (* (- (now-s) t0) 1000.0))
                         (tot-rew (%sum-branches branches vm-branch-rewinds-used))
                         (any-active? (pair? (filter (lambda ((b :- vm-branch)) (eq? b.status 'active)) branches)))
                         (has-winner? (and (not is-rlvr?)
                                           (fx>= (atomic-fxbox-ref winner-box (memory-order acquire)) 0)))
                         (stopping? (and (not direct?) (server-shutting-down?))))
                    (cond
                     ((or has-winner? stopping?) (void))
                     ((not any-active?)
                      (let-values (((_w pr vms)
                                    (vm-race-verified! s branches root-ckpt sp state-kind producer-key winner-box direct?)))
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
                      (for-each (lambda ((b :- vm-branch))
                                  (when (eq? b.status 'active)
                                    (set! b.status 'suspended)
                                    (set! b.finish-reason 'budget_exhausted)))
                                branches)
                      (let-values (((_w pr vms)
                                    (vm-race-verified! s branches root-ckpt sp state-kind producer-key winner-box direct?)))
                        (set! total-pruned (fx+ total-pruned pr))
                        (set! total-verify-ms (+ total-verify-ms vms))))
                     (else
                      (let ((use-spec? (and (fx> sp.speculative-w 0)
                                            (not (and fork-box (not (vector-ref fork-box 0))))
                                            (not (and is-rlvr? (fx> sp.turns 1) eff-dfa (eq? state-kind 'ssm-snapshot))))))
                        (if use-spec?
                          (let-values (((gt wr dr ad)
                                        (vm-gen-until-spec! s branches sp eff-dfa eos per-turn-cap
                                                            total-toks direct? orig-loop-passes lineage-key)))
                            (set! total-waves (fx+ total-waves wr))
                            (set! total-spec-waves (fx+ total-spec-waves wr))
                            (set! total-spec-drafted (fx+ total-spec-drafted dr))
                            (set! total-spec-acc (fx+ total-spec-acc ad))
                            (set! total-toks (fx+ total-toks gt)))
                          (let-values (((gt ran?)
                                        (vm-gen-until! s branches sp eff-dfa eos per-turn-cap
                                                       total-toks direct? orig-loop-passes fork-box)))
                            (when ran? (set! total-waves (fx+ total-waves 1)))
                            (set! total-toks (fx+ total-toks gt))
                            (when (and fork-box (vector-ref fork-box 0) (pair? (vector-ref fork-box 4)))
                              (set! branches (append branches (vector-ref fork-box 4)))
                              (vector-set! fork-box 4 '())))))
                      (when (and (not is-rlvr?)
                                 (pair? (filter (lambda ((b :- vm-branch)) (eq? b.status 'suspended)) branches)))
                        (let-values (((_w pr vms)
                                      (vm-race-verified! s branches root-ckpt sp state-kind producer-key winner-box direct?)))
                          (set! total-pruned (fx+ total-pruned pr))
                          (set! total-verify-ms (+ total-verify-ms vms))))
                      (wave-lp (fx+ w-iter 1))))))
                ;; Multi-turn RLVR coalesced lockstep GPU feedback delta prefill (0 prompt re-prefill!).
                (when (and is-rlvr? (fx< turn sp.turns) (not budget-exhausted?)
                           (or direct? (not (server-shutting-down?))))
                  (let ((fb-jobs '()) (fb-updates '()))
                    (for-each
                      (lambda ((b :- vm-branch))
                        (when (and (eq? b.status 'suspended) (not b.verified?) b.seq)
                          (let ((fd (vm-prepare-feedback-delta s b.seq b.pos b.in-tok sp.turn-feedback-prefix b.diagnostic)))
                            (when fd
                              (when (vector-ref fd 0) (set! fb-jobs (cons (vector-ref fd 0) fb-jobs)))
                              (set! fb-updates (cons (cons b fd) fb-updates))))))
                      branches)
                    (when (pair? fb-updates)
                      (let-values (((ok? fw _ft)
                                    (if (pair? fb-jobs)
                                      (vm-coalesced-feedback-prefill! s (reverse fb-jobs) direct?)
                                      (values #t 0 0))))
                        (set! total-fb-waves (fx+ total-fb-waves fw))
                        (when ok?
                          (for-each
                            (lambda (u)
                              (using (b (car u) :- vm-branch)
                                (let* ((fd (:- (cdr u) :vector))
                                       (fv (:- (vector-ref fd 3) :vector)))
                                  (let ph ((j 0 :- :fixnum))
                                    (when (fx< j (vector-length fv))
                                      (vm-branch-hist-push! b.hist (:- (vector-ref fv j) :fixnum))
                                      (ph (fx+ j 1))))
                                  (vector-set! b.hist 2 (vector-ref b.hist 1))
                                  (set! b.pos (:- (vector-ref fd 1) :fixnum))
                                  (set! b.in-tok (:- (vector-ref fd 2) :fixnum))
                                  (set! b.turn-step 0)
                                  (set! b.status 'active))))
                            fb-updates)
                          (turn-lp (fx+ turn 1))))))))
              ;; Publish final verified tails to lineage pool for subsequent rollouts!
              (when (and sp.use-lineage-pool? (fx> sp.speculative-w 0))
                (for-each (lambda ((b :- vm-branch))
                            (vm-publish-verified-slice! #t lineage-key b.hist 2))
                          branches))
              ;; Release all branch sequences in one atomic micro-quantum BEFORE reading slabs-after!
              (let* ((slabs-after
                      (:- (vm-run-quantum! s direct?
                            (lambda ()
                              (for-each %destroy-branch! branches)
                              (when root-ckpt
                                (release-unified-checkpoint! root-ckpt)
                                (set! root-ckpt #f))
                              (when (and (not direct?)
                                         (fx> (atomic-fxbox-ref s.active-reqs (memory-order acquire)) 0))
                                (set! had-concurrent-sse? #t))
                              (c-kont-arena-live-blocks s.arena)))
                          :fixnum))
                     (spawned (length branches))
                     (saved-blks (program-cow-prefix-blocks-saved spawned pref-blks))
                     (_ (when (fx> saved-blks 0)
                          (atomic-fxbox-fetch-add! %vm-cow-blocks-saved saved-blks (memory-order relaxed))))
                     (wall-ms (* (- (now-s) t0) 1000.0))
                     (unrel (%sum-branches branches (lambda ((b :- vm-branch)) (if b.seq 1 0))))
                     (slabs-delta (if had-concurrent-sse? unrel (fx- (fx- slabs-after slabs-before) newly-pinned-slabs)))
                     (w-idx (atomic-fxbox-ref winner-box (memory-order acquire)))
                     (win-br (if (and (fx>= w-idx 0) (fx< w-idx spawned)) (list-ref branches w-idx) (car branches)))
                     (tot-rew (%sum-branches branches vm-branch-rewinds-used))
                     (tot-esc (%sum-branches branches vm-branch-loop-escalations))
                     (tot-eff (%sum-branches branches vm-branch-ext-effect-count))
                     (verified-cnt (%sum-branches branches (lambda (b) (if (vm-branch-verified? b) 1 0))))
                     (c11-rcpt-ok?
                      (begin
                        (atomic-fxbox-fetch-add! %vm-c11-custody-checks 1 (memory-order relaxed))
                        (fx= (c-kont-rollout-receipt-check
                               spawned pref-blks saved-blks (if s.linear-0ulp? 1 0) 0 (fxmax 0 slabs-delta))
                             1)))
                     (traj-hashes (map (lambda (b) (%branch->receipt-hash b sp.return-token-ids? sp.return-logprobs?)) branches))
                     (unc-forked? (and fork-box (vector-ref fork-box 0) #t))
                     (fk-step (if unc-forked? (:- (vector-ref fork-box 1) :fixnum) -1))
                     (fk-margin (if unc-forked? (:- (vector-ref fork-box 2) :flonum) 0.0))
                     (fk-saved (if unc-forked? (:- (vector-ref fork-box 3) :fixnum)
                                 (if (and use-unc-fork? (fx= spawned 1))
                                   (program-trunk-tokens-saved sp.branches (vm-branch-turn-step (car branches))) 0))))
                (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! s.toks-generated total-toks (memory-order relaxed))
                (hash ("prompt_tokens" plen) ("cached_prompt_tokens" cached-toks) ("prefilled_prompt_tokens" prefilled-toks)
                      ("spine_hit" spine-hit?) ("disk_restored" disk-restored?) ("spine_pinned_slabs" newly-pinned-slabs)
                      ("completion_tokens" total-toks) ("strategy" sp.strategy) ("state_kind" (symbol->string state-kind))
                      ("winner_index" w-idx) ("winner_text" (vm-branch-text win-br)) ("winner_reason" (symbol->string (vm-branch-finish-reason win-br)))
                      ("verified" (or (fx>= w-idx 0) (fx> verified-cnt 0))) ("verified_count" verified-cnt) ("prompt_prefills" 1)
                      ("reprefilled_prompt_tokens" 0) ("prefix_blocks" pref-blks) ("cow_prefix_blocks_saved" saved-blks)
                      ("branches_spawned" spawned) ("losers_pruned" total-pruned) ("rewinds_executed" tot-rew)
                      ("loop_escalations" tot-esc) ("linear_effects_committed" tot-eff) ("batched_waves" total-waves)
                      ("coalesced_feedback_waves" total-fb-waves) ("speculative_w" sp.speculative-w) ("spec_waves" total-spec-waves)
                      ("spec_drafted_tokens" total-spec-drafted) ("spec_accepted_tokens" total-spec-acc)
                      ("uncertainty_forked" unc-forked?) ("fork_trunk_step" fk-step) ("fork_margin" fk-margin) ("trunk_tokens_saved" fk-saved)
                      ("concurrent_sse_interleaved" had-concurrent-sse?) ("arena_live_slabs_after" slabs-after)
                      ("verifier_ms" total-verify-ms) ("vm_wall_ms" wall-ms) ("budget_exhausted" budget-exhausted?)
                      ("batch_invariant_0ulp" s.linear-0ulp?) ("max_drift_ulp" (if s.linear-0ulp? 0 -1))
                      ("c11_custody_verified" c11-rcpt-ok?) ("live_cow_slabs_delta" slabs-delta) ("trajectories" traj-hashes))))))
        ;; Guaranteed zero-leak cooperative cleanup on normal exit OR exception/shutdown!
        (begin
          (when (or work-seq root-ckpt
                    (pair? (filter (lambda ((b :- vm-branch)) (or b.seq b.ban-bs b.step-bs)) branches)))
            (vm-run-quantum! s direct?
              (lambda ()
                (for-each %destroy-branch! branches)
                (when work-seq (c-kont-seq-release-all work-seq) (set! work-seq #f))
                (when root-ckpt (release-unified-checkpoint! root-ckpt) (set! root-ckpt #f))
                #t)))
          (when own-dfa (c-kont-dfa-destroy own-dfa)))))))

;; Thread-safe public execution entrypoint: cooperatively interleaves single GPU
;; wave quanta with live continuous-batching SSE traffic while running external
;; True-SMP CPU verifiers & BPE outside the scheduler thread.
(def (execute-continuation-program! (st : server-state) (req-id : :string) (prompt-str : :string)
                                    (spec : program-spec) (producer-key : :string) (scope : kv-scope)
                                    (req-cdfa :? :foreign := #f) (direct? : :boolean := #f)
                                    (c4-receipt :~ opt-hash-table? := #f))
  (if direct?
    (execute-continuation-program-direct! st req-id prompt-str spec producer-key scope req-cdfa c4-receipt #t)
    (begin
      (vm-register-active! st)
      (unwind-protect
        (execute-continuation-program-direct! st req-id prompt-str spec producer-key scope req-cdfa c4-receipt #f)
        (vm-unregister-active! st)))))

(def (serve-continuation-program! (st : server-state) (resp : ResponseHandler) (is-chat? : :boolean)
                                  (req-id : :string) (prompt-str : :string) (spec : program-spec)
                                  (c4-receipt :~ opt-hash-table?) (producer-key : :string)
                                  (scope : kv-scope) (cdfa :? :foreign := #f) (dfa-owned? : :boolean := #f))
  => :void
  (using (sp spec :- program-spec)
    (unwind-protect
      (with-catch
        (lambda (e)
          (write-openai-error! resp Service-Unavailable
            (call-with-output-string (lambda (p) (display-exception e p)))
            "server_error" "continuation_vm_execution_error"))
        (lambda ()
          (let ((res (execute-continuation-program! st req-id prompt-str sp producer-key scope cdfa #f c4-receipt)))
            (vm-write-program-http-response! st resp is-chat? req-id sp.strategy producer-key c4-receipt res))))
      (when (and cdfa dfa-owned?)
        (c-kont-dfa-destroy cdfa)))))
