;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Kontinuum Engine:
;;;   - Native Multi-Shot Continuation Tree Search (MCTS / Best-of-N) with
;;;     O(1) COW KV Forking and fan-out parallel branch scoring
;;;   - Agent Suspend/Resume Lifecycle driven by Gerbil-Ascent Incremental Scheduler

(import :clan/poo/object
        :tao3k/kontinuum/runtime/concurrency/objects
        :tao3k/kontinuum/runtime/continuation/objects
        :tao3k/kontinuum/runtime/recurrent-state/objects
        :tao3k/kontinuum/compiler/ascent-scheduler/objects
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(def (list-fold (f : :procedure) init (xs : :list))
  (if (null? xs) init (list-fold f (f (car xs) init) (cdr xs))))

(export (struct-out tree-search-report)
        run-continuation-tree-search
        (struct-out deep-tree-report)
        run-deep-continuation-tree
        (struct-out agent-lifecycle-report)
        run-agent-suspend-lifecycle)

;;; ----------------------------------------------------------------------------
;;; 1. Native Multi-Shot Continuation Tree Search (MCTS / Best-of-N)
;;; ----------------------------------------------------------------------------
(defstruct tree-search-report
  ((winner-branch       :? :t)
   (winner-score        :? :real)
   (winner-tokens       :  :list)
   (total-branches      :  :fixnum)
   (surviving-branches  :  :fixnum)
   (pruned-branches     :  :fixnum)
   (logical-kv-blocks   :  :fixnum)
   (physical-kv-blocks  :  :fixnum)
   (kv-sharing-ratio    :  :flonum)
   (kv-blocks-reclaimed :  :fixnum)
   (kv-pool-stats       :  :list))
  id: tao3k/kontinuum#tree-search-report
  transparent: #t
  final: #t)

(def (run-continuation-tree-search (pool : kv-pool)
                                   (prompt-tokens :~ (list-of? string?) :- :list)
                                   (branch-specs : :list)
                                   (score-fn : :procedure)
                                   (prune-threshold : :real := 50))
  => tree-search-report
  ;; 1. Prefill shared prompt prefix ONCE into root RecurrentState.
  (let* ((root-st
          (list-fold (lambda (tok acc) (state-append-token acc tok))
                (make-initial-state pool MLAState. "deepseek-v3-mla-mvp")
                prompt-tokens))
         ;; 2. Express branching declaratively via delimited continuation `fork-branches!`.
         (branches-eff
          (reset
            (let ((branch (fork-branches! branch-specs)))
              branch)))
         (k (fork-effect-k branches-eff))
         (specs (fork-effect-branches branches-eff))
         ;; 3. Invoke multi-shot continuation `k` on the owning thread to branch
         ;;    cleanly (respecting Gambit's dynamic-wind / unwind-protect discipline),
         ;;    then dispatch each COW-forked branch via work-stealing `parallel-map-list`
         ;;    (`:std/sync/nursery` `parallel-map`, zero bare `spawn`)!
         (branch-work
          (map (lambda (spec)
                 (let ((chosen (k spec))
                       (child-st (state-fork root-st)))
                   (cons chosen child-st)))
               specs))
         (results
          (parallel-map-list
            (lambda (work)
              (let* ((chosen (car work))
                     (child-st (cdr work))
                     (label (car chosen))
                     (gen-tokens (cdr chosen))
                     (mid-st (list-fold (lambda (tok acc) (state-append-token acc tok))
                                        child-st gen-tokens))
                     (score (score-fn label (state-tokens mid-st))))
                (if (< score prune-threshold)
                  ;; Early prune via backtrack + instant KV reclaim!
                  (let ((freed (state-reclaim! mid-st)))
                    (list 'pruned label score freed (length (state-block-ids mid-st)) '()))
                  (list 'alive label score 0 (length (state-block-ids mid-st))
                        (state-tokens mid-st) mid-st))))
            branch-work))
         (pruned (filter (lambda (r) (eq? (car r) 'pruned)) results))
         (alive (filter (lambda (r) (eq? (car r) 'alive)) results))
         (sorted-alive (list-sort (lambda (a b) (> (caddr a) (caddr b))) alive))
         (winner (and (pair? sorted-alive) (car sorted-alive)))
         (logical-blocks (list-fold (lambda (r acc) (+ acc (list-ref r 4))) 0 results))
         (stats-before-cleanup (kv-pool-stats pool))
         (physical-allocs (cdr (assq 'total-allocs stats-before-cleanup)))
         (sharing-ratio (if (> logical-blocks 0)
                          (- 1.0 (/ (exact->inexact physical-allocs)
                                    (exact->inexact logical-blocks)))
                          0.0))
         (pruned-reclaimed (list-fold (lambda (r acc) (+ acc (cadddr r))) 0 pruned)))
    ;; Release root handle (winner retains its blocks).
    (state-reclaim! root-st)
    (make-tree-search-report
     (and winner (cadr winner))
     (and winner (caddr winner))
     (if winner (list-ref winner 5) '())
     (length specs)
     (length alive)
     (length pruned)
     logical-blocks
     physical-allocs
     sharing-ratio
     pruned-reclaimed
     (kv-pool-stats pool))))

;;; ----------------------------------------------------------------------------
;;; 1B. Deep Multi-Level Recursive Continuation Tree (MCTS / Speculative Tree)
;;;     Demonstrates nested delimited `fork-branches!` + mid-tree
;;;     `suspend-for-tool!` + early `backtrack!` pruning + zero-leak reclamation
;;;     over 64+ leaf trajectories sharing a long prefix.
;;; ----------------------------------------------------------------------------
(defstruct deep-tree-report
  ((depth                     : :fixnum)
   (branching-factor          : :fixnum)
   (total-trajectories        : :fixnum)
   (pruned-trajectories       : :fixnum)
   (tool-suspensions          : :fixnum)
   (winner-score              : :real)
   (logical-kv-blocks         : :fixnum)
   (physical-kv-blocks        : :fixnum)
   (kv-sharing-ratio          : :flonum)
   (live-blocks-after-reclaim : :fixnum)
   (zero-leak?                : :boolean)
   (us-per-trajectory         : :flonum))
  id: tao3k/kontinuum#deep-tree-report
  transparent: #t
  final: #t)

(def (run-deep-continuation-tree (pool : kv-pool)
                                 (prefix-len : :fixnum)
                                 (depth : :fixnum)
                                 (branching : :fixnum))
  => deep-tree-report
  (let* ((t0 (host-clock-now-s))
         (prompt (let loop ((i 0) (acc '()))
                   (if (>= i prefix-len)
                     (reverse acc)
                     (loop (+ i 1) (cons (string-append "ctx:" (number->string i)) acc)))))
         (root-st (list-fold (lambda (tok acc) (state-append-token acc tok))
                             (make-initial-state pool MLAState. "kontinuum-deep-mcts")
                             prompt))
         (total-leaves 0)
         (pruned-count 0)
         (tool-suspends 0)
         (logical-blocks 0)
         (best-score -1)
         (best-st #f))

    ;; Recursive delimited continuation explorer:
    ;; At each depth, captures a multi-shot continuation with `fork-branches!`,
    ;; optionally suspends mid-tree for a verifier tool via `suspend-for-tool!`,
    ;; and immediately prunes low-potential branches via `backtrack!` + reclaim.
    (def (explore-node st cur-depth path-score)
      (if (= cur-depth depth)
        (begin
          (set! total-leaves (+ total-leaves 1))
          (set! logical-blocks (+ logical-blocks (length (state-block-ids st))))
          (if (> path-score best-score)
            (begin
              (when best-st (state-reclaim! best-st))
              (set! best-score path-score)
              (set! best-st st))
            (begin
              (set! pruned-count (+ pruned-count 1))
              (state-reclaim! st))))
        (let* ((choices (let loop ((b 0) (acc '()))
                          (if (>= b branching) (reverse acc) (loop (+ b 1) (cons b acc)))))
               (eff (reset
                      (let ((b (fork-branches! choices)))
                        ;; Mid-tree tool verification suspension at depth 1 on winning line!
                        (if (and (= cur-depth 1) (= b (- branching 1)))
                          (let ((v (suspend-for-tool! "symbolic-check" '("lemma") 20)))
                            (cons b v))
                          (cons b "fast-pass")))))
               (k (fork-effect-k eff)))
          (for-each
            (lambda (b)
              (let* ((child-st (state-fork st))
                     (step-res (k b))
                     (resolved
                      (if (suspend-effect? step-res)
                        (begin
                          (set! tool-suspends (+ tool-suspends 1))
                          ((suspend-effect-k step-res) "verified-ok"))
                        step-res))
                     (tok (string-append "d" (number->string cur-depth)
                                         ":b" (number->string (car resolved))))
                     (next-st (state-append-token child-st tok))
                     (next-score (+ (* path-score 3) (* (+ b 1) 11)
                                    (if (string=? (cdr resolved) "verified-ok") 25 0))))
                ;; Mid-tree early pruning via delimited continuation backtrack on weakest branch at depth 1
                (if (and (= cur-depth 1) (= b 0))
                  (let ((bt (reset (backtrack! 'low-value-subtree))))
                    (when (backtrack-effect? bt)
                      (set! pruned-count (+ pruned-count 1))
                      (set! total-leaves (+ total-leaves 1))
                      (set! logical-blocks (+ logical-blocks (length (state-block-ids next-st))))
                      (state-reclaim! next-st)))
                  (explore-node next-st (+ cur-depth 1) next-score))))
            choices)
          (state-reclaim! st))))

    (explore-node root-st 0 0)
    (let* ((elapsed-s (max 0.000001 (- (host-clock-now-s) t0)))
           (stats (kv-pool-stats pool))
           (physical (cdr (assq 'total-allocs stats)))
           (live (cdr (assq 'live-blocks stats)))
           (winner-blocks (if best-st (length (state-block-ids best-st)) 0))
           (sharing (if (> logical-blocks 0)
                      (- 1.0 (/ (exact->inexact physical) (exact->inexact logical-blocks)))
                      0.0))
           (us-per-traj (/ (* elapsed-s 1000000.0) (exact->inexact (max 1 total-leaves)))))
      (make-deep-tree-report
       depth branching total-leaves pruned-count tool-suspends best-score
       logical-blocks physical sharing live (= live winner-blocks) us-per-traj))))

;;; ----------------------------------------------------------------------------
;;; 2. Agent Suspend / Resume Lifecycle driven by Gerbil-Ascent Incremental Scheduler
;;;    Demonstrates:
;;;      - Continuation captures live agent execution state via `suspend-for-tool!`
;;;      - Ascent derives HBM offload actions for long-ETA suspended agents
;;;      - Time advances -> Ascent derives predictive HBM prefetch right before resume
;;;      - Continuation resumes in-place with 0 recomputed tokens!
;;; ----------------------------------------------------------------------------
(defstruct agent-lifecycle-report
  ((agent-count        : :fixnum)
   (offload-decisions  : :fixnum)
   (prefetch-decisions : :fixnum)
   (hbm-after-offload  : :fixnum)
   (hbm-after-prefetch : :fixnum)
   (resumed-outputs    : :list)
   (recomputed-tokens  : :fixnum)
   (kv-pool-stats      : :list))
  id: tao3k/kontinuum#agent-lifecycle-report
  transparent: #t
  final: #t)

(def (tier->code (tier :? :symbol))
  => :fixnum
  (case tier
    ((hbm) +tier-hbm+)
    ((dram) +tier-dram+)
    ((rdma) +tier-rdma+)
    (else +tier-hbm+)))

(def (run-agent-suspend-lifecycle (pool : kv-pool) (agent-specs : :list))
  => agent-lifecycle-report
  ;; Each agent-spec is `(cid initial-tokens tool-name eta-ms post-tool-tokens)`
  (let* ((sched (create-ascent-scheduler))
         (parked
          (map
            (lambda (spec)
              (match spec
                ([cid init-toks tool-name eta-ms post-toks]
                 (let ((st (list-fold (lambda (t acc) (state-append-token acc t))
                                 (make-initial-state pool PagedKVState.)
                                 init-toks)))
                   ;; Run agent up to its tool call; continuation suspends cleanly!
                   (let ((eff
                          (reset
                            (let ((tool-res (suspend-for-tool! tool-name init-toks eta-ms)))
                              ;; Continuation resumes here after tool completes!
                              (cons tool-res post-toks)))))
                     (list cid st eff))))))
            agent-specs)))

    (def (sync-scheduler! pressure-flag eta-override-fn)
      (let ((status-rows '())
            (eta-rows '())
            (kv-rows '())
            (tier-rows '()))
        (for-each
          (lambda (entry)
            (let* ((cid (car entry))
                   (st (cadr entry))
                   (eff (caddr entry))
                   (eta (eta-override-fn cid (suspend-effect-eta-ms eff))))
              (set! status-rows (cons (list cid +status-suspended+) status-rows))
              (set! eta-rows (cons (list cid eta) eta-rows))
              (for-each
                (lambda (bid)
                  (set! kv-rows (cons (list cid bid) kv-rows))
                  (set! tier-rows (cons (list bid (tier->code (kv-pool-block-tier pool bid)))
                                        tier-rows)))
                (state-block-ids st))))
          parked)
        (scheduler-update!
          sched
          `((cont_status . ,status-rows)
            (cont_eta . ,eta-rows)
            (cont_kv . ,kv-rows)
            (block_tier . ,tier-rows)
            (hbm_pressure . ,(if pressure-flag '((1)) '()))))
        (scheduler-query-plan sched)))

    ;; Phase A: Under HBM pressure, Ascent identifies long-ETA suspended KV blocks to offload.
    (let* ((plan-a (sync-scheduler! #t (lambda (_cid eta) eta)))
           (offload-rows (cdr (assq 'offload plan-a))))
      (for-each
        (lambda (row) (kv-pool-set-tier! pool (cadr row) 'dram))
        offload-rows)
      (let ((hbm-after-offload (kv-pool-hbm-used pool)))
        ;; Phase B: Tools are 50ms away from finishing -> Ascent derives predictive prefetch!
        (let* ((plan-b (sync-scheduler! #t (lambda (_cid _eta) 50)))
               (prefetch-rows (cdr (assq 'prefetch plan-b))))
          (for-each
            (lambda (row) (kv-pool-set-tier! pool (cadr row) 'hbm))
            prefetch-rows)
          (let* ((hbm-after-prefetch (kv-pool-hbm-used pool))
                 ;; Phase C: Resume every suspended continuation directly in-process!
                 ;; Zero prompt/prefix recomputation!
                 (resumed
                  (map
                    (lambda (entry)
                      (let* ((cid (car entry))
                             (st (cadr entry))
                             (eff (caddr entry))
                             (k (suspend-effect-k eff))
                             (tool-out (string-append "tool-ok:" (suspend-effect-tool-name eff)))
                             (cont-out (k tool-out))
                             (final-st (list-fold (lambda (t acc) (state-append-token acc t))
                                             st (cdr cont-out))))
                        (list cid (car cont-out) (state-tokens final-st))))
                    parked)))
            (make-agent-lifecycle-report
             (length agent-specs)
             (length offload-rows)
             (length prefetch-rows)
             hbm-after-offload
             hbm-after-prefetch
             resumed
             0
             (kv-pool-stats pool))))))))
