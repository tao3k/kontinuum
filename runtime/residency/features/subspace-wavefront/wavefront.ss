;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Shot Continuation Branching Wavefront, In-Loop Conjunctive Relational
;;; Oracle Pruning & Zero-Rollback GDN Prefix Commit Engine
;;; (`runtime/residency/features/subspace-wavefront/wavefront.ss`).
;;;
;;; Pure runtime owner with zero `server/` imports:
;;;   - Bridges `runtime/residency/subspace-vocab-wavefront.ss` pre-GEMV
;;;     active-subspace sparse `Q6_K` `LM-Head` (+ tenant-isolated LoRA).
;;;   - Runs linearizable delimited-continuation effect handlers (`fork-effect-k!`,
;;;     `resume-effect-k!`, `abort-effect-k!`, `with-continuation-epoch`) and
;;;     zero-capture tail-resumptive handlers with strict continuation conservation.
;;;   - Evaluates GDN chunk waves against immutable state (`cow_copy_bytes = 0`),
;;;     committing prefix tokens only after a surviving branch clears all oracles.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/residency/subspace-vocab-wavefront
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers)

(export +emmu-effect-subspace-narrow+
        +emmu-effect-wavefront-fork+
        evaluate-conjunctive-relational-oracles
        make-subspace-narrow-effect-handler
        make-multishot-wavefront-fork-handler
        make-tail-wavefront-fork-handler
        execute-subspace-continuation-wavefront!)

(def +emmu-effect-subspace-narrow+ 'emmu/narrow-vocab-subspace)
(def +emmu-effect-wavefront-fork+  'emmu/fork-wavefront-branches)

(def (%u32-low (n : :integer)) => :integer
  (bitwise-and n #xFFFFFFFF))

;; Fail-closed conjunctive multi-oracle relational/logic verifier.
;; `named-oracles`: non-empty list of `(name-str . (lambda (branch-ht) -> boolean))`.
;; Empty list, any `#f`, or any raised exception fails closed (`admitted = #f`).
(def (evaluate-conjunctive-relational-oracles (named-oracles : :list) branch-ht
                                              short-circuit?: (sc? #f))
  (if (null? named-oracles)
    (values #f (hash ("admitted" #f) ("reason" "empty-oracle-list") ("results" '())))
    (let lp ((xs named-oracles) (all-ok? #t) (recs '()))
      (if (or (null? xs) (and sc? (not all-ok?)))
        (values all-ok? (hash ("admitted" all-ok?) ("results" (reverse recs))))
        (let* ((pair (car xs))
               (onm  (car pair))
               (ofn  (cdr pair))
               (err? #f)
               (ok?  (and (procedure? ofn)
                          (with-catch
                            (lambda (_) (set! err? #t) #f)
                            (lambda () (if (ofn branch-ht) #t #f))))))
          (lp (cdr xs)
              (and all-ok? ok?)
              (cons (hash ("oracle" onm) ("passed" ok?) ("errored" err?)) recs)))))))

;; Zero-capture tail-resumptive handler for `'emmu/narrow-vocab-subspace`.
;; Payload: `(list syntax-ids)` -> returns a packed result hash.
(def (make-subspace-narrow-effect-handler (vocab-size : :fixnum)
                                          scope-ids: (scope-ids #f)
                                          deny-ids: (deny-ids '())
                                          pred-fn: (pred-fn #f))
  (cons +emmu-effect-subspace-narrow+
        (make-tail-effect-handler
          (lambda (payload)
            (let ((syn (list-ref payload 0)))
              (let-values (((ok? code cands-or-err rep)
                            (narrow-active-vocab-subspace
                              vocab-size syn scope-ids: scope-ids
                              deny-ids: deny-ids pred-fn: pred-fn)))
                (hash ("ok" ok?)
                      ("status" code)
                      ("cand_ids" (and ok? cands-or-err))
                      ("report" (or rep cands-or-err)))))))))

(def (%branch-better? a b) => :boolean
  (vocab-topk-better? (hash-get a "score") (hash-get a "token_id")
                      (hash-get b "score") (hash-get b "token_id")))

;; Shared pure deterministic winner election guaranteeing observational equivalence
;; between `'multishot` and `'tail-direct` dispatch modes.
(def (%finalize-wavefront-election (W : :fixnum)
                                   (forked-k : :fixnum)
                                   (disposed-k : :fixnum)
                                   (evals-rev : :list)
                                   (survs-rev : :list)
                                   (pruned : :fixnum)
                                   (mode-str : :string))
  (let ((evals (reverse evals-rev))
        (survs (reverse survs-rev)))
    (if (null? survs)
      (hash ("ok"                 #f)
            ("status"             422)
            ("error"              "all-wavefront-branches-pruned")
            ("dispatch_mode"      mode-str)
            ("wave_width"         W)
            ("branches_evaluated" W)
            ("forked_k"           forked-k)
            ("disposed_k"         disposed-k)
            ("leaked_k"           (fx- forked-k disposed-k))
            ("winner"             #f)
            ("survivors"          '())
            ("pruned_count"       pruned)
            ("evaluations"        evals))
      (let ((win (let wlp ((xs (cdr survs)) (best (car survs)))
                   (if (null? xs) best
                     (wlp (cdr xs)
                          (if (%branch-better? (car xs) best) (car xs) best))))))
        (hash ("ok"                 #t)
              ("status"             200)
              ("dispatch_mode"      mode-str)
              ("wave_width"         W)
              ("branches_evaluated" W)
              ("forked_k"           forked-k)
              ("disposed_k"         disposed-k)
              ("leaked_k"           (fx- forked-k disposed-k))
              ("winner"             win)
              ("survivor_count"     (length survs))
              ("survivors"          survs)
              ("pruned_count"       pruned)
              ("evaluations"        evals))))))

;; Multi-shot continuation fork & in-loop relational pruning handler.
;; Payload: `candidates` (list of `(token-id . score)` pairs, `1 <= W <= +max-wavefront-width+`).
(def (make-multishot-wavefront-fork-handler (named-oracles : :list)
                                            short-circuit?: (sc? #f)
                                            forked-count-box: (fk-b #f)
                                            disposed-count-box: (dp-b #f))
  (cons +emmu-effect-wavefront-fork+
        (lambda (candidates ek)
          (let ((W (if (list? candidates) (length candidates) 0)))
            (cond
             ((or (fx< W 1) (fx> W +max-wavefront-width+))
              (abort-effect-k! ek)
              (when (atomic-fxbox? dp-b) (atomic-fxbox-fetch-add! dp-b 1 (memory-order relaxed)))
              (hash ("ok" #f) ("status" 400) ("error" "invalid-wavefront-fork-width")
                    ("dispatch_mode" "multishot") ("branches_evaluated" 0)
                    ("forked_k" 0) ("disposed_k" 1) ("survivors" '()) ("pruned_count" 0)))
             (else
              (let ((clones (fork-effect-k! ek W))
                    (disposed 0)
                    (evals-rev '())
                    (survs-rev '())
                    (pruned 0))
                (when (atomic-fxbox? fk-b) (atomic-fxbox-fetch-add! fk-b W (memory-order relaxed)))
                (let lp ((idx 0) (cs candidates) (ks clones))
                  (when (and (pair? cs) (pair? ks))
                    (let* ((pair (car cs))
                           (tid  (car pair))
                           (sc   (cdr pair))
                           (k    (car ks))
                           (b-in (hash ("branch_index" idx) ("token_id" tid) ("score" sc)))
                           (err? #f)
                           (res  (with-catch
                                   (lambda (_e) (set! err? #t) b-in)
                                   (lambda () (resume-effect-k! k b-in)))))
                      (set! disposed (fx+ disposed 1))
                      (let ((brec (if (hash-table? res) res b-in)))
                        (let-values (((pass? orep)
                                      (if err?
                                        (values #f (hash ("admitted" #f) ("reason" "branch-raised")))
                                        (evaluate-conjunctive-relational-oracles
                                          named-oracles brec short-circuit?: sc?))))
                          (let ((rec (hash ("branch_index" idx)
                                           ("token_id"     tid)
                                           ("score"        sc)
                                           ("admitted"     pass?)
                                           ("branch_state" brec)
                                           ("oracle"       orep))))
                            (set! evals-rev (cons rec evals-rev))
                            (if pass?
                              (set! survs-rev (cons rec survs-rev))
                              (set! pruned (fx+ pruned 1)))))))
                    (lp (fx+ idx 1) (cdr cs) (cdr ks))))
                (when (atomic-fxbox? dp-b) (atomic-fxbox-fetch-add! dp-b disposed (memory-order relaxed)))
                (%finalize-wavefront-election W W disposed evals-rev survs-rev pruned "multishot"))))))))

;; Opt-in zero-capture tail-resumptive wavefront fork handler.
;; Evaluates `(branch-fn b-in)` directly across all `W` candidates without invoking
;; `fork-effect-k!`, reporting `forked_k = 0`, `disposed_k = 0`, `leaked_k = 0`,
;; `branches_evaluated = W`, and `dispatch_mode = "tail-direct"`.
(def (make-tail-wavefront-fork-handler (named-oracles : :list)
                                       branch-fn: (branch-fn #f)
                                       short-circuit?: (sc? #f))
  (cons +emmu-effect-wavefront-fork+
        (make-tail-effect-handler
          (lambda (candidates)
            (let ((W (if (list? candidates) (length candidates) 0)))
              (if (or (fx< W 1) (fx> W +max-wavefront-width+))
                (hash ("ok" #f) ("status" 400) ("error" "invalid-wavefront-fork-width")
                      ("dispatch_mode" "tail-direct") ("branches_evaluated" 0)
                      ("forked_k" 0) ("disposed_k" 0) ("leaked_k" 0)
                      ("survivors" '()) ("pruned_count" 0))
                (let lp ((idx 0) (cs candidates) (evals-rev '()) (survs-rev '()) (pruned 0))
                  (if (null? cs)
                    (%finalize-wavefront-election W 0 0 evals-rev survs-rev pruned "tail-direct")
                    (let* ((pair (car cs))
                           (tid  (car pair))
                           (sc   (cdr pair))
                           (b-in (hash ("branch_index" idx) ("token_id" tid) ("score" sc)))
                           (err? #f)
                           (res  (if (procedure? branch-fn)
                                   (with-catch
                                     (lambda (_e) (set! err? #t) b-in)
                                     (lambda () (branch-fn b-in)))
                                   b-in))
                           (brec (if (hash-table? res) res b-in)))
                      (let-values (((pass? orep)
                                    (if err?
                                      (values #f (hash ("admitted" #f) ("reason" "branch-raised")))
                                      (evaluate-conjunctive-relational-oracles
                                        named-oracles brec short-circuit?: sc?))))
                        (let ((rec (hash ("branch_index" idx)
                                         ("token_id"     tid)
                                         ("score"        sc)
                                         ("admitted"     pass?)
                                         ("branch_state" brec)
                                         ("oracle"       orep))))
                          (lp (fx+ idx 1)
                              (cdr cs)
                              (cons rec evals-rev)
                              (if pass? (cons rec survs-rev) survs-rev)
                              (if pass? pruned (fx+ pruned 1))))))))))))))

;; Closed-loop subspace wavefront executor:
;;   1. Exact 64-bit `(domain_tag, policy_seal)` gate (`403` incl. `u32` collision).
;;   2. Read-only GDN evaluation (`execute-gdn-wy-eval-fanout!`, immutable state).
;;   3. Pre-GEMV active-subspace sparse `Q6_K` `LM-Head` (+ optional sparse LoRA).
;;   4. Multi-shot `fork-effect-k!` across Top-`W` candidates inside pinned epoch,
;;      running `branch-probe-fn` and conjunctive relational oracle pruning.
;;   5. Total prune (`422`) or `commit?: #f` (`200`) -> `committed_len = 0`;
;;      verified winner with `commit?: #t` -> `execute-gdn-wy-commit-prefix-fanout!`.
;; Returns `(values ok? code report-hash)`.
(def (execute-subspace-continuation-wavefront!
       (gdn-plan : gdn-chunk-wave-plan)
       (gdn-s : :f32vector) (gdn-q : :f32vector) (gdn-k : :f32vector)
       (gdn-v : :f32vector) (gdn-alpha : :f32vector) (gdn-beta : :f32vector)
       (gdn-delta : :f32vector) (gdn-out : :f32vector)
       (proposed-commit : :fixnum)
       (V : :fixnum) (H : :fixnum)
       (x-f32 : :f32vector) (wn-f32 : :f32vector) (eps : :flonum)
       (w-q6k-u8 : :u8vector)
       (syntax-ids : :list)
       (named-oracles : :list)
       (slab-pool : worker-slab-pool)
       req-domain req-policy-seal
       expected-domain expected-policy-seal
       scope-ids: (scope-ids #f)
       deny-ids: (deny-ids '())
       pred-fn: (pred-fn #f)
       deltas: (deltas '())
       wave-width: (wave-w 4)
       softcap: (softcap 0.0)
       epoch: (ep 1)
       branch-probe-fn: (probe-fn #f)
       commit?: (commit? #t))
  (let ((T (gdn-chunk-wave-plan-chunk-len gdn-plan)))
    (cond
     ((or (not (integer? req-domain)) (<= req-domain 0)
          (not (integer? expected-domain)) (<= expected-domain 0)
          (not (string? req-policy-seal)) (fx= (string-length req-policy-seal) 0)
          (not (string? expected-policy-seal)) (fx= (string-length expected-policy-seal) 0))
      (values #f 400 (hash ("error" "invalid-domain-or-policy-seal")
                           ("committed_len" 0) ("gdn_mutated" #f) ("rows_loaded" 0))))
     ((or (not (= req-domain expected-domain))
          (not (string=? req-policy-seal expected-policy-seal)))
      (values #f 403 (hash ("error" "wavefront-policy-or-tenant-mismatch")
                           ("u32_domain_collided"
                            (and (not (= req-domain expected-domain))
                                 (= (%u32-low req-domain) (%u32-low expected-domain))))
                           ("committed_len" 0) ("gdn_mutated" #f) ("rows_loaded" 0))))
     ((or (fx< wave-w 1) (fx> wave-w +max-wavefront-width+)
          (fx< proposed-commit 0) (fx> proposed-commit T))
      (values #f 400 (hash ("error" "invalid-wave-width-or-commit-len")
                           ("committed_len" 0) ("gdn_mutated" #f) ("rows_loaded" 0))))
     (else
      (let-values (((lok lcode lrep)
                    (execute-policy-sealed-subspace-lmhead!
                      1 V H x-f32 wn-f32 eps w-q6k-u8 syntax-ids slab-pool
                      req-domain req-policy-seal expected-domain expected-policy-seal
                      scope-ids: scope-ids deny-ids: deny-ids pred-fn: pred-fn
                      deltas: deltas k-top: wave-w softcap: softcap)))
        (if (not lok)
          (let ((err (hash-copy lrep)))
            (hash-put! err "committed_len" 0)
            (hash-put! err "gdn_mutated" #f)
            (values #f lcode err))
          (let* ((_ev-sl (execute-gdn-wy-eval-fanout!
                           gdn-plan gdn-s gdn-q gdn-k gdn-v gdn-alpha gdn-beta
                           gdn-delta gdn-out slab-pool))
                 (cands  (vector-ref (hash-get lrep "topk_per_row") 0))
                 (fk-box (make-atomic-fxbox 0))
                 (dp-box (make-atomic-fxbox 0))
                 (wf-res
                   (with-continuation-epoch ep
                     (lambda ()
                       (with-oopp-effect-policy
                         (list (make-multishot-wavefront-fork-handler
                                 named-oracles
                                 forked-count-box: fk-box
                                 disposed-count-box: dp-box))
                         (lambda ()
                           (let ((choice (perform! +emmu-effect-wavefront-fork+ cands)))
                             (if (procedure? probe-fn)
                               (probe-fn choice gdn-out)
                               choice))))))))
            (if (not (hash-get wf-res "ok"))
              (values #f (hash-get wf-res "status")
                      (hash ("status"         'pruned-zero-rollback)
                            ("error"          (hash-get wf-res "error"))
                            ("committed_len"  0)
                            ("gdn_mutated"    #f)
                            ("cow_copy_bytes" 0)
                            ("rows_loaded"    (hash-get lrep "rows_loaded"))
                            ("bpat_savings"   (hash-get lrep "bpat_savings"))
                            ("forked_k"       (atomic-fxbox-ref fk-box (memory-order acquire)))
                            ("disposed_k"     (atomic-fxbox-ref dp-box (memory-order acquire)))
                            ("leaked_k"       (fx- (atomic-fxbox-ref fk-box (memory-order acquire))
                                                   (atomic-fxbox-ref dp-box (memory-order acquire))))
                            ("pruned_count"   (hash-get wf-res "pruned_count"))
                            ("evaluations"    (hash-get wf-res "evaluations"))))
              (let ((eff-commit (if commit? proposed-commit 0)))
                (when (fx> eff-commit 0)
                  (execute-gdn-wy-commit-prefix-fanout!
                    gdn-plan gdn-s gdn-k gdn-delta gdn-alpha eff-commit slab-pool))
                (values #t 200
                        (hash ("status"          (if commit? 'committed 'readonly-aborted))
                              ("domain_tag"      expected-domain)
                              ("policy_seal"     expected-policy-seal)
                              ("winner"          (hash-get wf-res "winner"))
                              ("survivor_count"  (hash-get wf-res "survivor_count"))
                              ("pruned_count"    (hash-get wf-res "pruned_count"))
                              ("forked_k"        (atomic-fxbox-ref fk-box (memory-order acquire)))
                              ("disposed_k"      (atomic-fxbox-ref dp-box (memory-order acquire)))
                              ("leaked_k"        (fx- (atomic-fxbox-ref fk-box (memory-order acquire))
                                                      (atomic-fxbox-ref dp-box (memory-order acquire))))
                              ("proposed_commit" proposed-commit)
                              ("committed_len"   eff-commit)
                              ("gdn_mutated"     (fx> eff-commit 0))
                              ("cow_copy_bytes"  0)
                              ("rows_loaded"     (hash-get lrep "rows_loaded"))
                              ("lora_applied"    (hash-get lrep "lora_applied"))
                              ("bpat_savings"    (hash-get lrep "bpat_savings"))
                              ("narrow"          (hash-get lrep "narrow")))))))))))))
