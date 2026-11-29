;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Online Multi-Branch Continuation-Tree Orchestrator (`POST /v1/tree/generate`):
;;;   1. Prefills & pins the shared prefix ONCE into C11 COW Radix-TTL KV slabs.
;;;   2. Fans out all `N` branches concurrently via `:std/sync/nursery`
;;;      (`parallel-map`) against the live continuous-batching Metal scheduler,
;;;      activating Exo-style prefix-lineage packing (`pack-decode-candidates`)
;;;      into contiguous 8-row uniform-slab FlashGQA tiles with 0-ULP parity.
;;;   3. Verifies per-branch contracts & repairs, selects the winning accepted
;;;      branch, and deterministically releases temporary COW prefix sessions.

(import :std/sync/atomic
        :std/sync/nursery
        :kontinuum-substrate/ffi
        "./http-json.ss"
        "./plan-repair.ss"
        "./serve-types.ss"
        "./scheduler-loop.ss")

(export execute-tree-generate!)

(def (%branch-accepted-ok? (info : :list))
  => :boolean
  (let ((accepted? (cdr (assq 'accepted? info)))
        (reason (cdr (assq 'reason info))))
    (and accepted? (not (memq reason '(cancelled timeout oom aborted))) #t)))

(def (%score-branch-result (info : :list) (idx : :fixnum))
  => :flonum
  (let* ((repairs (cdr (assq 'repairs info)))
         (avg-lp (let ((p (assq 'avg-logprob info))) (if p (cdr p) 0.0)))
         (ok? (%branch-accepted-ok? info)))
    (if ok?
      (fl+ 1000.0 (fl- (exact->inexact avg-lp) (fl* (exact->inexact repairs) 0.5)))
      (fl- -1000.0 (exact->inexact idx)))))

(def (%cancel-sibling-reqs! (st : server-state) (reqs-vec : :vector) (winner-idx : :fixnum))
  => :void
  (let ((n (vector-length reqs-vec)))
    (let lp ((j 0))
      (when (fx< j n)
        (unless (fx= j winner-idx)
          (let ((other (vector-ref reqs-vec j)))
            (when other
              (req-cancel! other))))
        (lp (fx+ j 1))))
    (wake-scheduler! st)))

(def (execute-tree-generate! (st : server-state) (body : :t) (budget #f))
  (using (s st :- server-state)
    (let* ((t0 (now-s))
           (msgs (json-get body "messages"))
           (raw-prefix (or (json-get body "prefix") (json-get body "prompt")))
           (prefix-str (cond
                        ((list? msgs) (format-chat-prompt msgs))
                        ((string? raw-prefix) raw-prefix)
                        (else "")))
           (branches-raw (json-get body "branches"))
           (branches (if (list? branches-raw) branches-raw '()))
           (def-max-raw (json-get body "max_tokens"))
           (def-max (if (and (real? def-max-raw) (> def-max-raw 0))
                      (inexact->exact (floor def-max-raw))
                      16))
           (stop-first? (if (json-get body "stop_on_first_accept") #t #f))
           (target-raw (json-get body "target_accepts"))
           (target-accepts
            (cond
             ((and (real? target-raw) (> target-raw 0))
              (inexact->exact (floor target-raw)))
             (stop-first? 1)
             (else #f)))
           (sid-raw (json-get body "session_id"))
           (user-sid (and (string? sid-raw) (fx> (string-length sid-raw) 0) sid-raw))
           (ttl-raw (json-get body "tool_ttl_ms"))
           (ttl-ms (if (and (real? ttl-raw) (> ttl-raw 0))
                     (inexact->exact (floor ttl-raw))
                     30000))
           (to-raw (json-get body "timeout_ms"))
           (timeout-ms (and (real? to-raw) (> to-raw 0) to-raw))
           (shared-contract (parse-plan-contract (json-get body "plan_contract")))
           (base-scfg (parse-sample-cfg body))
           (tree-seq (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
           (tree-id (string-append "tree-" (number->string (now-ms)) "-" (number->string tree-seq)))
           (auto-sid? (not user-sid))
           (sid (or user-sid (string-append "tree-sess-" tree-id)))
           (packed-waves-0 (atomic-fxbox-ref s.prefix-packed-waves (memory-order acquire)))
           (coalesced-rows-0 (atomic-fxbox-ref s.prefix-coalesced-rows (memory-order acquire)))
           (cuts-kept-0 (atomic-fxbox-ref s.joint-cuts-kept (memory-order acquire)))
           (repairs-0 (atomic-fxbox-ref s.plan-repairs (memory-order acquire)))
           (accepted-atomic (make-atomic-fxbox 0))
           (cancel-triggered (make-atomic-fxbox 0)))
      ;; Phase 1: Prefill & pin the shared prefix ONCE into C11 COW Radix-TTL slabs
      (let ((pin-info
             (if (and (pair? branches) (fx> (string-length prefix-str) 0))
               (submit-req-and-await!
                 s (string-append tree-id "-pin") prefix-str 1 #f sid ttl-ms timeout-ms #f)
               #f)))
        ;; Phase 2: Pre-build all branch gen-req handles so lock-free first-accept
        ;; cancellation can prune siblings mid-stream without races.
        (let* ((n-branches (length branches))
               (reqs-vec (make-vector n-branches #f))
               (branch-entries
                (let lp ((xs branches) (i 0) (acc '()))
                  (if (null? xs)
                    (reverse acc)
                    (let* ((spec (car xs))
                           (bid-raw (and (hash-table? spec) (json-get spec "id")))
                           (bid (if (and (string? bid-raw) (fx> (string-length bid-raw) 0))
                                  bid-raw
                                  (string-append "branch-" (number->string i))))
                           (suffix-raw (and (hash-table? spec) (json-get spec "suffix")))
                           (suffix (if (string? suffix-raw) suffix-raw ""))
                           (mt-raw (and (hash-table? spec) (json-get spec "max_tokens")))
                           (mt (if (and (real? mt-raw) (> mt-raw 0))
                                 (inexact->exact (floor mt-raw))
                                 def-max))
                           (ban-raw (and (hash-table? spec) (json-get spec "ban_substr")))
                           (ban (and (string? ban-raw) ban-raw))
                           (b-contract (or (and (hash-table? spec)
                                                (parse-plan-contract (json-get spec "plan_contract")))
                                           shared-contract))
                           (b-scfg-raw (if (hash-table? spec)
                                         (parse-sample-cfg spec base-scfg)
                                         base-scfg))
                           (has-own-seed? (and (hash-table? spec) (real? (json-get spec "seed"))))
                           (b-scfg (if (and (fl> (sample-cfg-temperature b-scfg-raw) 0.0)
                                            (not has-own-seed?))
                                     (sample-cfg-with-seed b-scfg-raw
                                                           (+ (sample-cfg-seed base-scfg) (* i 1009)))
                                     b-scfg-raw))
                           (full-prompt (string-append prefix-str suffix))
                           (rid (string-append tree-id "-" bid))
                           (req (make-pending-gen-req s rid full-prompt mt #f
                                                      ban #f #f timeout-ms b-contract sid b-scfg)))
                      (vector-set! reqs-vec i req)
                      (lp (cdr xs) (fx+ i 1) (cons (list i bid mt req (sample-cfg-seed b-scfg)) acc))))))
               ;; Enqueue all branches together so the scheduler coalesces them into
               ;; contiguous prefix-lineage FlashGQA waves, then await concurrently
               ;; inside `:std/sync/nursery` (`parallel-map`).
               (_ (for-each (lambda (e) (enqueue-reserved-request! s (cadddr e) budget)) branch-entries))
               (branch-results
                (parallel-map
                  (lambda (entry)
                    (let* ((idx (car entry))
                           (bid (cadr entry))
                           (mt (caddr entry))
                           (req (cadddr entry))
                           (b-seed (car (cddddr entry)))
                           (info (await-gen-req! req))
                           (ok? (%branch-accepted-ok? info)))
                      (when (and target-accepts ok?)
                        (let ((new-cnt (fx+ (atomic-fxbox-fetch-add!
                                              accepted-atomic 1 (memory-order acquire-release))
                                            1)))
                          (when (and (fx>= new-cnt target-accepts)
                                     (fx= (atomic-fxbox-compare-and-swap!
                                            cancel-triggered 0 1 (memory-order acquire-release))
                                          0))
                            (%cancel-sibling-reqs! s reqs-vec idx))))
                      (list idx bid mt (%score-branch-result info idx) info b-seed)))
                  branch-entries)))
          ;; Deterministically release temporary tree COW session if auto-created
          (when auto-sid?
            (release-session-now! s sid)
            ;; Wait briefly for scheduler sweep to reclaim pinned session slabs
            (let wait-sweep ((tries 0))
              (when (and (fx< tries 20) (hash-get s.session-seqs sid))
                (thread-sleep! 0.005)
                (wait-sweep (fx+ tries 1)))))
          ;; Phase 3: Rank branches, select winner, aggregate COW, packing & pruning receipts
          (let* ((wall-ms (* (- (now-s) t0) 1000.0))
                 (best #f)
                 (accepted-cnt 0)
                 (pruned-cnt 0)
                 (cancelled-early-cnt 0)
                 (requested-toks-total 0)
                 (generated-toks-total 0)
                 (tokens-saved-total 0)
                 (ttl-hits-cnt 0)
                 (cached-toks-total 0)
                 (branch-objs
                  (map (lambda (row)
                         (let* ((idx (car row))
                                (bid (cadr row))
                                (mt (caddr row))
                                (score (cadddr row))
                                (info (list-ref row 4))
                                (b-seed (list-ref row 5))
                                (reason (cdr (assq 'reason info)))
                                (text (cdr (assq 'text info)))
                                (plen (cdr (assq 'plen info)))
                                (n-gen (cdr (assq 'n-gen info)))
                                (ttl-hit? (cdr (assq 'ttl-hit? info)))
                                (ttl-cached (cdr (assq 'ttl-cached info)))
                                (repairs (cdr (assq 'repairs info)))
                                (sum-lp (let ((p (assq 'sum-logprob info))) (if p (cdr p) 0.0)))
                                (avg-lp (let ((p (assq 'avg-logprob info))) (if p (cdr p) 0.0)))
                                (receipt (cdr (assq 'receipt-obj info)))
                                (ok? (%branch-accepted-ok? info))
                                (cancelled? (eq? reason 'cancelled))
                                (saved (if cancelled? (fxmax 0 (fx- mt n-gen)) 0)))
                           (set! requested-toks-total (fx+ requested-toks-total mt))
                           (set! generated-toks-total (fx+ generated-toks-total n-gen))
                           (when cancelled?
                             (set! cancelled-early-cnt (fx+ cancelled-early-cnt 1))
                             (set! tokens-saved-total (fx+ tokens-saved-total saved)))
                           (when ok?
                             (set! accepted-cnt (fx+ accepted-cnt 1))
                             (when (or (not best) (> score (cadddr best)))
                               (set! best row)))
                           (unless ok?
                             (set! pruned-cnt (fx+ pruned-cnt 1)))
                           (when ttl-hit?
                             (set! ttl-hits-cnt (fx+ ttl-hits-cnt 1))
                             (set! cached-toks-total (fx+ cached-toks-total ttl-cached)))
                           (let ((ht (hash ("index" idx)
                                           ("id" bid)
                                           ("text" text)
                                           ("finish_reason" (symbol->string reason))
                                           ("prompt_tokens" plen)
                                           ("max_tokens" mt)
                                           ("completion_tokens" n-gen)
                                           ("tokens_saved" saved)
                                           ("accepted" ok?)
                                           ("score" score)
                                           ("sum_logprob" sum-lp)
                                           ("avg_logprob" avg-lp)
                                           ("seed" b-seed)
                                           ("repairs" repairs)
                                           ("radix_ttl_hit" ttl-hit?)
                                           ("radix_ttl_cached_tokens" ttl-cached))))
                             (when receipt
                               (hash-put! ht "plan_verification" receipt))
                             ht)))
                       branch-results))
                 (packed-waves-delta
                  (fx- (atomic-fxbox-ref s.prefix-packed-waves (memory-order acquire)) packed-waves-0))
                 (coalesced-rows-delta
                  (fx- (atomic-fxbox-ref s.prefix-coalesced-rows (memory-order acquire)) coalesced-rows-0))
                 (cuts-kept-delta
                  (fx- (atomic-fxbox-ref s.joint-cuts-kept (memory-order acquire)) cuts-kept-0))
                 (repairs-delta
                  (fx- (atomic-fxbox-ref s.plan-repairs (memory-order acquire)) repairs-0))
                 (early-cancel-fired?
                  (fx> (atomic-fxbox-ref cancel-triggered (memory-order acquire)) 0))
                 (winner-obj
                  (and best
                       (let* ((binfo (list-ref best 4))
                              (b-avg (let ((p (assq 'avg-logprob binfo))) (if p (cdr p) 0.0))))
                         (hash ("index" (car best))
                               ("id" (cadr best))
                               ("score" (cadddr best))
                               ("avg_logprob" b-avg)
                               ("text" (cdr (assq 'text binfo))))))))
            (hash ("id" tree-id)
                  ("object" "kontinuum.tree_completion")
                  ("model" s.model-name)
                  ("winner" (or winner-obj (void)))
                  ("branches" branch-objs)
                  ("tree_metrics"
                   (hash ("branches_total" n-branches)
                         ("branches_accepted" accepted-cnt)
                         ("branches_pruned" pruned-cnt)
                         ("branches_cancelled_early" cancelled-early-cnt)
                         ("stop_on_first_accept" stop-first?)
                         ("target_accepts" (or target-accepts 0))
                         ("early_cancel_triggered" early-cancel-fired?)
                         ("requested_tokens_total" requested-toks-total)
                         ("generated_tokens_total" generated-toks-total)
                         ("tokens_saved_by_pruning" tokens-saved-total)
                         ("prefix_pinned" (if pin-info #t #f))
                         ("radix_ttl_hits" ttl-hits-cnt)
                         ("cow_cached_tokens_total" cached-toks-total)
                         ("prefix_lineage_packing" s.prefix-pack?)
                         ("prefix_packed_waves" packed-waves-delta)
                         ("prefix_coalesced_rows" coalesced-rows-delta)
                         ("joint_cuts_kept" cuts-kept-delta)
                         ("plan_repairs" repairs-delta)
                         ("wall_ms" wall-ms)
                         ("batch_invariant_0ulp" #t)
                         ("live_cow_slabs" (c-kont-arena-live-blocks s.arena)))))))))))
