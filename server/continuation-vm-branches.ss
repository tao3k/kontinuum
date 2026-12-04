;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Continuation-VM Branch Tuple, Telemetry Counters & Core Branch Primitives
;;; (`server/continuation-vm-branches.ss`). Extracted from `server/continuation-vm.ss`
;;; to keep every server module strictly well below the 1,000-line structural ceiling.
;;; Typed AOT hot-path module (consumes POO-lowered snapshots), zero untyped wildcards.

(import :std/control
        :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/effect-handlers
        :tao3k/kontinuum/server/effect-syntax
        :tao3k/kontinuum/server/continuation-demand-ascent
        :tao3k/kontinuum/server/fact-store
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/checkpoint-protocol
        :tao3k/kontinuum/server/program-verifiers
        :tao3k/kontinuum/server/continuation-vm-spec
        :tao3k/kontinuum/server/continuation-vm-prefill)

(export %vm-rewind-prompt-tag
        %vm-programs-run
        %vm-rlvr-groups-run
        %vm-branches-forked
        %vm-rewinds-total
        %vm-losers-pruned
        %vm-cow-blocks-saved
        %vm-loop-escalations
        %vm-linear-effects
        %vm-buffered-tool-commits
        %vm-barrier-blocked-rewinds
        %vm-c11-custody-checks
        %sum-branches
        %take-up-to
        reset-continuation-vm-metrics!
        continuation-vm-metrics
        (struct-out vm-branch)
        %release-branch-seq!
        %destroy-branch!
        %ban-substr-on-bitset!
        %text-hits-delimiter?
        vm-fork-k!
        vm-set-loop-depth!
        vm-with-linear-effect!
        vm-commit-buffered-tool-effect!
        vm-branch-unified-barrier-floor
        vm-plan-qsa-rewind
        vm-rewind-with-constraint!
        vm-invalidate-branches-by-facts!)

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
(def %vm-linear-effects          (make-atomic-fxbox 0))
(def %vm-buffered-tool-commits   (make-atomic-fxbox 0))
(def %vm-barrier-blocked-rewinds (make-atomic-fxbox 0))
(def %vm-c11-custody-checks      (make-atomic-fxbox 0))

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
          %vm-buffered-tool-commits %vm-barrier-blocked-rewinds %vm-c11-custody-checks))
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
        ("buffered_tool_commits" (atomic-fxbox-ref %vm-buffered-tool-commits (memory-order acquire)))
        ("barrier_blocked_rewinds" (atomic-fxbox-ref %vm-barrier-blocked-rewinds (memory-order acquire)))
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
   (committed-out-pos    :- :fixnum)     ;; SSE flushed output watermark
   (ext-effect-count     :- :fixnum)
   (linear-effect-box    :  AtomicFxBox)
   (verified?            :- :boolean)
   (reward               :- :flonum)
   (diagnostic           :- :string)
   (hint-ban             :? :string)
   (rewind-us            :- :flonum)
   (turns-done           :- :fixnum)
   (hist                 :- :vector)
   ;; C5 x C8 buffered `<think>` external tool commit floor & C3 x C8 QSA block cursors:
   (tool-commit-floor    :- :fixnum)
   (qsa-complete-blocks  :- :fixnum)
   (qsa-tail-tokens      :- :fixnum))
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
;; 3. Composable Continuation-VM Branch Primitives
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
              (let ((init-pos (checkpoint-restore-view-materialized-kv-pos rv)))
                (cons (make-vm-branch
                        i bseed bseq bbs sbs has-b? 'active 'length
                        init-pos
                        (checkpoint-restore-view-pending-input-tok rv)
                        (checkpoint-restore-view-dfa-state rv)
                        (checkpoint-restore-view-sampler-step rv)
                        0 -1 '() '() "" 14695981039346656037
                        0 init-loop-depth 0 0 ext-cnt (make-atomic-fxbox 0)
                        #f 0.0 "" #f 0.0 0 (vm-make-branch-hist pvec-safe 64)
                        0
                        (qsa-rewind-complete-blocks init-pos)
                        (qsa-rewind-tail-tokens init-pos))
                      acc))))))))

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
        (with-commit-barrier 'vm-linear-effect effect-thunk)
        (set! b.ext-effect-count (fx+ b.ext-effect-count 1))
        (set! b.committed-out-pos (fxmax b.committed-out-pos b.pos))
        (set! b.tool-commit-floor (fxmax b.tool-commit-floor b.pos))
        (atomic-fxbox-fetch-add! %vm-linear-effects 1 (memory-order relaxed))
        #t)
      #f)))

;; `C5 x C8` (`EscapeVelocityComposition.lean` Thm 4): commit a buffered external
;; tool write inside `<think>` where SSE output has NOT flushed yet (`committed-out-pos`
;; stays untouched, e.g. `0`!). Wraps `effect-thunk` in an unbypassable `with-commit-barrier`
;; and monotonically advances `b.tool-commit-floor = max(b.tool-commit-floor, commit-pos)`.
(def (vm-commit-buffered-tool-effect! (br : vm-branch)
                                      (effect-thunk : :procedure)
                                      (commit-pos : :fixnum := -1))
  => :fixnum
  (using (b br :- vm-branch)
    (let ((eff-pos (if (fx>= commit-pos 0) commit-pos b.pos)))
      (with-commit-barrier 'vm-buffered-tool effect-thunk)
      (set! b.ext-effect-count (fx+ b.ext-effect-count 1))
      (set! b.tool-commit-floor (fxmax b.tool-commit-floor (fxmax 0 eff-pos)))
      (atomic-fxbox-fetch-add! %vm-buffered-tool-commits 1 (memory-order relaxed))
      b.tool-commit-floor)))

(def (vm-branch-unified-barrier-floor (br : vm-branch)) => :fixnum
  (using (b br :- vm-branch)
    (unified-barrier-floor b.committed-out-pos b.tool-commit-floor)))

;; `C3 x C8` + `C9b` QSA rewind & dense-bypass plan matching `kont_qwen4_moe.h:244-254`.
(def (vm-plan-qsa-rewind (p-min : :fixnum)
                         (token-budget : :fixnum := 2048)
                         (indexer-cost-toks : :fixnum := 0))
  => :list
  (let ((pm (fxmax 0 p-min)))
    (:- `((p_min . ,pm)
          (complete_blocks . ,(qsa-rewind-complete-blocks pm))
          (tail_tokens . ,(qsa-rewind-tail-tokens pm))
          (use_sparse . ,(qsa-should-use-sparse? pm token-budget indexer-cost-toks)))
        :list)))

;; Primitive 3 (`rewind-with-constraint`): SRFI-226 atomic 6-tuple rollback
;; compiled via static `with-certified-effects` (`'abort-only` zero-capture mode!).
;; Restores `(kvPos, ssmPos, dfaState, rngStep)` AND demotes any straddling 4-token
;; QSA compressed block (`b < p_min / 4`, tail `p_min % 4`), enforcing unified
;; `max(committed-out-pos, tool-commit-floor)` BEFORE releasing `b.seq`.
(def (vm-rewind-with-constraint! (s : server-state) (br : vm-branch)
                                 (root-ckpt : unified-checkpoint) (max-rewinds : :fixnum)
                                 (state-kind : :symbol) (producer-key : :string)
                                 (temperature : :flonum) (reason : :symbol)
                                 (off-tok : :fixnum) (diag : :string) (hint-ban :? :string))
  => :boolean
  (using (b br :- vm-branch)
    (let ((rewound? #f))
      (with-certified-effects
        ((vm-rewind (info _k)
           (let ((t-rw0 (now-s))
                 (r-sym (list-ref info 0))
                 (r-tok (list-ref info 1))
                 (r-diag (list-ref info 2))
                 (r-hint (list-ref info 3))
                 (target-pos (unified-checkpoint-materialized-kv-pos root-ckpt))
                 (eff-floor (unified-barrier-floor b.committed-out-pos b.tool-commit-floor)))
             (cond
              ;; C5 x C8 unified barrier floor: NEVER drop live seq or rewind behind
              ;; flushed SSE OR buffered `<think>` external tool commit — escalate to 'unresolved.
              ((not (rewind-cut-admitted? target-pos b.committed-out-pos b.tool-commit-floor))
               (atomic-fxbox-fetch-add! %vm-barrier-blocked-rewinds 1 (memory-order relaxed))
               (set! b.status 'unresolved)
               (set! b.diagnostic (string-append "barrier_floor_blocked:" r-diag))
               (set! rewound? #f))
              ((fx>= b.rewinds-used max-rewinds)
               (%release-branch-seq! b)
               (set! b.status 'exhausted)
               (set! b.diagnostic r-diag)
               (set! rewound? #f))
              (else
               (%release-branch-seq! b)
               (let* ((next-rew (fx+ b.rewinds-used 1))
                      (prev-ext b.ext-effect-count)
                      (rv (restore-unified-checkpoint!
                            root-ckpt
                            expected-state-kind: state-kind
                            current-producer-digest: producer-key
                            current-committed-pos: eff-floor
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
                                 eff-floor
                                 target-pos
                                 (fxmax 0 rdfa)
                                 (fxmax 0 rrng))
                               1)))
                     (atomic-fxbox-fetch-add! %vm-c11-custody-checks 1 (memory-order relaxed))
                     (unless (and c11-rb-ok?
                                  (program-branch-rollback-coherent?
                                    rpos rpos rdfa rrng
                                    target-pos
                                    (unified-checkpoint-dfa-state root-ckpt)
                                    (unified-checkpoint-sampler-step root-ckpt)
                                    eff-floor prev-ext b.ext-effect-count))
                       (error "Atomic 6-tuple branch rollback coherence violated" b.idx)))
                   (set! b.seq (checkpoint-restore-view-seq rv))
                   (set! b.pos rpos) (set! b.in-tok (checkpoint-restore-view-pending-input-tok rv))
                   (set! b.dfa-state rdfa) (set! b.step rrng) (set! b.turn-step 0) (set! b.first-tok -1)
                   (set! b.rev-ids '()) (set! b.rev-lps '()) (set! b.text "")
                   (set! b.logits-chain 14695981039346656037)
                   (set! b.qsa-complete-blocks (qsa-rewind-complete-blocks rpos))
                   (set! b.qsa-tail-tokens (qsa-rewind-tail-tokens rpos))
                   (vm-branch-hist-reset! b.hist (fx+ rpos 1))
                   (set! b.rewinds-used next-rew)
                   (when (> temperature 0.0)
                     (set! b.seed (bitwise-and (+ b.seed 1000003) #xffffffffffffffff)))
                   (set! b.status 'active)
                   (set! b.diagnostic (string-append "rewound:" (symbol->string r-sym) ":" r-diag))
                   (set! b.rewind-us (+ b.rewind-us (* (- (now-s) t-rw0) 1000000.0)))
                   (atomic-fxbox-fetch-add! %vm-rewinds-total 1 (memory-order relaxed))
                   (set! rewound? #t))))))))
        (perform! 'vm-rewind (list reason off-tok diag hint-ban)))
      rewound?)))

;; Surgical multi-branch `p_min` invalidation over `(branch . frame-demand-descriptor)` pairs:
;;   - Immune siblings outside `cone(retracted)` are NEVER disturbed (status untouched).
;;   - Affected branches with `p_min < max(committed-out-pos, tool-commit-floor)` escalate to `'unresolved`.
;;   - Affected branches exceeding `max-rewinds` report `'rewind-budget-exhausted`.
;;   - Eligible affected branches report `'rewind-to` with exact `p_min` & QSA `(blocks, tail)`.
(def (vm-invalidate-branches-by-facts! (branch-demand-pairs : :list)
                                       (retracted-facts : :list)
                                       (max-rewinds : :fixnum))
  (let ((decisions '())
        (immune-idxs '()))
    (for-each
      (lambda (pr)
        (let* ((br (:- (car pr) vm-branch))
               (dm (:- (cdr pr) frame-demand-descriptor))
               (pm (frame-demand-pmin dm retracted-facts)))
          (using (b br :- vm-branch)
            (if (not pm)
              (set! immune-idxs (cons b.idx immune-idxs))
              (let* ((p  (:- pm :fixnum))
                     (fl (unified-barrier-floor
                           (fxmax b.committed-out-pos (frame-demand-descriptor-sse-flushed dm))
                           (fxmax b.tool-commit-floor (frame-demand-descriptor-tool-commit-floor dm))))
                     (act (cond
                           ((fx< p fl)
                            (atomic-fxbox-fetch-add! %vm-barrier-blocked-rewinds 1 (memory-order relaxed))
                            (set! b.status 'unresolved)
                            (set! b.diagnostic "barrier_floor_blocked:fact_retraction")
                            'escalate-unresolved)
                           ((fx>= b.rewinds-used max-rewinds)
                            (set! b.status 'exhausted)
                            'rewind-budget-exhausted)
                           (else
                            (set! b.qsa-complete-blocks (qsa-rewind-complete-blocks p))
                            (set! b.qsa-tail-tokens (qsa-rewind-tail-tokens p))
                            'rewind-to))))
                (set! decisions
                      (cons (make-invalidation-decision
                              b.idx b.idx act p fl
                              (qsa-rewind-complete-blocks p)
                              (qsa-rewind-tail-tokens p)
                              #t #f (frame-demand-descriptor-opaque-top? dm))
                            decisions)))))))
      branch-demand-pairs)
    (values (reverse decisions) (reverse immune-idxs))))
