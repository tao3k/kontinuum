;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Level Recursive Continuation-Tree Search (`POST /v1/tree/search`):
;;;   - Executes depth >= 2 beam/tree expansion over hierarchical parent-child
;;;     COW Radix-TTL KV sessions (`parent-session-id` -> child `session-id`),
;;;     inheriting ancestor KV slabs in O(1) without re-prefilling the root.
;;;   - Fans out multi-family sibling frontiers concurrently via `:std/sync/nursery`
;;;     (`parallel-map`) so `pack-decode-candidates` coalesces heterogeneous
;;;     lineages into uniform-slab FlashGQA waves with 0-ULP parity.
;;;   - Prunes rejected / low-scoring frontiers between rounds (beam pruning) and
;;;     supports per-round lock-free first-accept / K-accept mid-stream cancellation.
;;;   - Reclaims all nested COW Radix-TTL sessions bottom-up (`live_cow_slabs == 0`).

(import :std/sync/atomic
        :kontinuum-substrate/ffi
        "./http-json.ss"
        "./plan-repair.ss"
        "./serve-types.ss"
        "./scheduler-loop.ss"
        "../actor-protocol/engine-actor.ss")

(export execute-tree-search!)

(def (%accepted-ok? (info : :list))
  => :boolean
  (let ((accepted? (cdr (assq 'accepted? info)))
        (reason (cdr (assq 'reason info))))
    (and accepted? (not (memq reason '(cancelled timeout oom aborted))) #t)))

(def (%score-node (info : :list) (idx : :fixnum) (parent-score : :real))
  => :flonum
  (let* ((repairs (cdr (assq 'repairs info)))
         (avg-lp (let ((p (assq 'avg-logprob info))) (if p (cdr p) 0.0)))
         (ok? (%accepted-ok? info)))
    (if ok?
      (fl+ (exact->inexact parent-score)
           (fl+ 1000.0 (fl- (exact->inexact avg-lp) (fl* (exact->inexact repairs) 0.5))))
      (fl- -10000.0 (exact->inexact idx)))))

(def (%insert-desc (item : :list) (sorted : :list) (score-fn : :procedure))
  => :list
  (if (null? sorted)
    (list item)
    (if (> (score-fn item) (score-fn (car sorted)))
      (cons item sorted)
      (cons (car sorted) (%insert-desc item (cdr sorted) score-fn)))))

(def (%sort-desc (xs : :list) (score-fn : :procedure))
  => :list
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      acc
      (lp (cdr rest) (%insert-desc (car rest) acc score-fn)))))

(def (%take-n (xs : :list) (k : :fixnum))
  => :list
  (if (or (null? xs) (fx<= k 0))
    '()
    (cons (car xs) (%take-n (cdr xs) (fx- k 1)))))

(def (%cancel-siblings! (st : server-state) (reqs-vec : :vector) (winner-idx : :fixnum))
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

(def (%release-sessions-bottom-up! (st : server-state) (sessions-by-depth : :list))
  => :void
  ;; Zero-sleep single-writer completion receipts bottom-up (zero `thread-sleep!`,
  ;; zero cross-thread `session-seqs` polling).
  (for-each
    (lambda (level-sids)
      (release-sessions-and-await! st level-sids))
    sessions-by-depth))

(def (execute-tree-search! (st : server-state) (body : :t) (on-round #f) (budget #f))
  (using (s st :- server-state)
    (let* ((t0 (now-s))
           (msgs (json-get body "messages"))
           (raw-prefix (or (json-get body "prefix") (json-get body "prompt")))
           (prefix-str (cond
                        ((list? msgs) (format-chat-prompt msgs))
                        ((string? raw-prefix) raw-prefix)
                        (else "")))
           (rounds-raw (json-get body "rounds"))
           (rounds (if (list? rounds-raw) rounds-raw '()))
           (n-rounds (length rounds))
           (ttl-raw (json-get body "tool_ttl_ms"))
           (ttl-ms (if (and (real? ttl-raw) (> ttl-raw 0))
                     (inexact->exact (floor ttl-raw))
                     30000))
           (to-raw (json-get body "timeout_ms"))
           (timeout-ms (and (real? to-raw) (> to-raw 0) to-raw))
           (base-scfg (parse-sample-cfg body))
           (search-seq (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
           (search-id (string-append "tsearch-" (number->string (now-ms)) "-" (number->string search-seq)))
           (packed-waves-0 (atomic-fxbox-ref s.prefix-packed-waves (memory-order acquire)))
           (coalesced-rows-0 (atomic-fxbox-ref s.prefix-coalesced-rows (memory-order acquire)))
           (cuts-kept-0 (atomic-fxbox-ref s.joint-cuts-kept (memory-order acquire)))
           (repairs-0 (atomic-fxbox-ref s.plan-repairs (memory-order acquire)))
           (sessions-by-depth '())
           (round-summaries '())
           (total-expanded 0)
           (total-accepted 0)
           (total-pruned 0)
           (total-cancelled-early 0)
           (total-subtrees-avoided 0)
           (total-pin-hits 0)
           (total-branch-hits 0)
           (total-cow-cached 0)
           (total-tokens-saved 0)
           (total-repaired-survived 0)
           (best-leaf #f))
      (try
        ;; Frontier node representation: (list node-id prompt-str parent-sid score lineage-list)
        (let round-loop ((depth 0)
                         (rem-rounds rounds)
                         (frontier (list (list "root" prefix-str #f 0.0 '()))))
          (when (and (pair? rem-rounds) (pair? frontier))
            (let* ((rspec (car rem-rounds))
                   (next-rounds (cdr rem-rounds))
                   (r-branches-raw (and (hash-table? rspec) (json-get rspec "branches")))
                   (r-branches (if (list? r-branches-raw) r-branches-raw '()))
                   (def-mt-raw (and (hash-table? rspec) (json-get rspec "max_tokens")))
                   (def-mt (if (and (real? def-mt-raw) (> def-mt-raw 0))
                             (inexact->exact (floor def-mt-raw))
                             16))
                   (bw-raw (and (hash-table? rspec) (json-get rspec "beam_width")))
                   (beam-width (if (and (real? bw-raw) (> bw-raw 0))
                                 (inexact->exact (floor bw-raw))
                                 (if (null? next-rounds) 1 2)))
                   (stop-first? (and (hash-table? rspec) (json-get rspec "stop_on_first_accept") #t))
                   (ta-raw (and (hash-table? rspec) (json-get rspec "target_accepts")))
                   (target-accepts
                    (cond
                     ((and (real? ta-raw) (> ta-raw 0))
                      (inexact->exact (floor ta-raw)))
                     (stop-first? 1)
                     (else #f)))
                   (r-contract (and (hash-table? rspec)
                                    (parse-plan-contract (json-get rspec "plan_contract"))))
                   (r-scfg (if (hash-table? rspec)
                             (parse-sample-cfg rspec base-scfg)
                             base-scfg))
                   ;; Step A: Pin each surviving frontier node into its own child COW session,
                   ;; inheriting ancestor slabs from `parent-sid` in O(1) via native `:std/actor`!
                   (pinned-frontier
                    (actor-fanout-branches!
                      s
                      `((search-id . ,search-id) (depth . ,depth) (phase . pin))
                      frontier
                      (lambda (fnode)
                        (let* ((fid (car fnode))
                               (fprompt (cadr fnode))
                               (parent-sid (caddr fnode))
                               (fscore (cadddr fnode))
                               (flineage (car (cddddr fnode)))
                               (csid (string-append search-id "-d" (number->string depth) "-" fid))
                               (pinfo (submit-req-and-await!
                                        s (string-append csid "-pin") fprompt 1 #f
                                        csid ttl-ms timeout-ms #f parent-sid)))
                          (list fid fprompt csid fscore flineage pinfo)))))
                   (level-sids (map caddr pinned-frontier))
                   (pin-hits 0)
                   (pin-cached 0))
              (set! sessions-by-depth (cons level-sids sessions-by-depth))
              (for-each
                (lambda (pf)
                  (let ((pinfo (car (cdr (cddddr pf)))))
                    (when (cdr (assq 'ttl-hit? pinfo))
                      (set! pin-hits (fx+ pin-hits 1))
                      (set! pin-cached (fx+ pin-cached (cdr (assq 'ttl-cached pinfo)))))))
                pinned-frontier)
              ;; Step B: Pre-build all (|frontier| * |r-branches|) expansion requests together
              (let* ((cand-specs
                      (let lp-f ((fs pinned-frontier) (idx 0) (acc '()))
                        (if (null? fs)
                          (reverse acc)
                          (let* ((pf (car fs))
                                 (fid (car pf))
                                 (fprompt (cadr pf))
                                 (csid (caddr pf))
                                 (fscore (cadddr pf))
                                 (flineage (car (cddddr pf))))
                            (let lp-b ((bs r-branches) (i idx) (acc2 acc))
                              (if (null? bs)
                                (lp-f (cdr fs) i acc2)
                                (let* ((bspec (car bs))
                                       (bid-raw (and (hash-table? bspec) (json-get bspec "id")))
                                       (bid (if (and (string? bid-raw) (fx> (string-length bid-raw) 0))
                                              bid-raw
                                              (string-append "b" (number->string i))))
                                       (node-id (if (null? flineage)
                                                  bid
                                                  (string-append fid "_" bid)))
                                       (suffix-raw (and (hash-table? bspec) (json-get bspec "suffix")))
                                       (suffix (if (string? suffix-raw) suffix-raw ""))
                                       (mt-raw (and (hash-table? bspec) (json-get bspec "max_tokens")))
                                       (mt (if (and (real? mt-raw) (> mt-raw 0))
                                             (inexact->exact (floor mt-raw))
                                             def-mt))
                                       (ban-raw (and (hash-table? bspec) (json-get bspec "ban_substr")))
                                       (ban (and (string? ban-raw) ban-raw))
                                       (b-contract (or (and (hash-table? bspec)
                                                            (parse-plan-contract (json-get bspec "plan_contract")))
                                                       r-contract))
                                       (b-scfg-raw (if (hash-table? bspec)
                                                     (parse-sample-cfg bspec r-scfg)
                                                     r-scfg))
                                       (has-own-seed? (and (hash-table? bspec) (real? (json-get bspec "seed"))))
                                       (b-scfg (if (and (fl> (sample-cfg-temperature b-scfg-raw) 0.0)
                                                        (not has-own-seed?))
                                                 (sample-cfg-with-seed
                                                   b-scfg-raw
                                                   (+ (sample-cfg-seed r-scfg) (* depth 100003) (* i 1009)))
                                                 b-scfg-raw))
                                       (full-prompt (string-append fprompt suffix))
                                       (rid (string-append search-id "-d" (number->string depth) "-" node-id))
                                       (req (make-pending-gen-req s rid full-prompt mt #f
                                                                  ban #f #f timeout-ms b-contract csid b-scfg)))
                                  (lp-b (cdr bs) (fx+ i 1)
                                        (cons (list i node-id full-prompt csid fscore
                                                    (append flineage (list bid)) mt req)
                                              acc2)))))))))
                     (n-cands (length cand-specs))
                     (reqs-vec (make-vector n-cands #f))
                     (accepted-atomic (make-atomic-fxbox 0))
                     (cancel-triggered (make-atomic-fxbox 0)))
                (for-each
                  (lambda (c)
                    (let ((idx (car c))
                          (req (list-ref c 7)))
                      (vector-set! reqs-vec idx req)
                      (enqueue-reserved-request! s req budget)))
                  cand-specs)
                ;; Step C: Supervise all branch expansions natively via `:std/actor`
                ;; (`with-actor-context` + `with-actor-nursery`) + SRFI-230 CAS pruning.
                (let* ((cand-results
                        (actor-fanout-branches!
                          s
                          `((search-id . ,search-id) (depth . ,depth) (phase . expand))
                          cand-specs
                          (lambda (c)
                            (let* ((idx (car c))
                                   (node-id (list-ref c 1))
                                   (full-prompt (list-ref c 2))
                                   (csid (list-ref c 3))
                                   (fscore (list-ref c 4))
                                   (lineage (list-ref c 5))
                                   (mt (list-ref c 6))
                                   (req (list-ref c 7))
                                   (info (await-gen-req! req))
                                   (ok? (%accepted-ok? info))
                                   (score (%score-node info idx fscore)))
                              (when (and target-accepts ok?)
                                (let ((new-cnt (fx+ (atomic-fxbox-fetch-add!
                                                      accepted-atomic 1 (memory-order acquire-release))
                                                    1)))
                                  (when (and (fx>= new-cnt target-accepts)
                                             (fx= (atomic-fxbox-compare-and-swap!
                                                    cancel-triggered 0 1 (memory-order acquire-release))
                                                  0))
                                    (%cancel-siblings! s reqs-vec idx))))
                              (list idx node-id full-prompt csid lineage mt score ok? info)))))
                       (accepted-rows (filter (lambda (r) (list-ref r 7)) cand-results))
                       (sorted-accepted (%sort-desc accepted-rows (lambda (r) (list-ref r 6))))
                       (survivors (%take-n sorted-accepted beam-width))
                       (r-accepted (length accepted-rows))
                       (r-kept (length survivors))
                       (r-pruned (fx- n-cands r-kept))
                       (r-cancelled 0)
                       (r-branch-hits 0)
                       (r-branch-cached 0)
                       (r-saved 0)
                       (branch-objs
                        (map (lambda (row)
                               (let* ((idx (list-ref row 0))
                                      (node-id (list-ref row 1))
                                      (lineage (list-ref row 4))
                                      (mt (list-ref row 5))
                                      (score (list-ref row 6))
                                      (ok? (list-ref row 7))
                                      (info (list-ref row 8))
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
                                      (cancelled? (eq? reason 'cancelled))
                                      (saved (if cancelled? (fxmax 0 (fx- mt n-gen)) 0)))
                                 (when cancelled?
                                   (set! r-cancelled (fx+ r-cancelled 1))
                                   (set! r-saved (fx+ r-saved saved)))
                                 (when ttl-hit?
                                   (set! r-branch-hits (fx+ r-branch-hits 1))
                                   (set! r-branch-cached (fx+ r-branch-cached ttl-cached)))
                                 (when (and ok? (fx> repairs 0))
                                   (set! total-repaired-survived (fx+ total-repaired-survived 1)))
                                 (let ((ht (hash ("index" idx)
                                                 ("id" node-id)
                                                 ("lineage" lineage)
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
                                                 ("repairs" repairs)
                                                 ("radix_ttl_hit" ttl-hit?)
                                                 ("radix_ttl_cached_tokens" ttl-cached))))
                                   (when receipt
                                     (hash-put! ht "plan_verification" receipt))
                                   ht)))
                             cand-results))
                       ;; Count downstream leaf subtrees avoided by mid-tree beam pruning
                       (next-fanout
                        (if (pair? next-rounds)
                          (let ((nb (and (hash-table? (car next-rounds))
                                         (json-get (car next-rounds) "branches"))))
                            (if (list? nb) (length nb) 0))
                          0))
                       (avoided (fx* r-pruned next-fanout)))
                  (set! total-expanded (fx+ total-expanded n-cands))
                  (set! total-accepted (fx+ total-accepted r-accepted))
                  (set! total-pruned (fx+ total-pruned r-pruned))
                  (set! total-cancelled-early (fx+ total-cancelled-early r-cancelled))
                  (set! total-subtrees-avoided (fx+ total-subtrees-avoided avoided))
                  (set! total-pin-hits (fx+ total-pin-hits pin-hits))
                  (set! total-branch-hits (fx+ total-branch-hits r-branch-hits))
                  (set! total-cow-cached (fx+ total-cow-cached (fx+ pin-cached r-branch-cached)))
                  (set! total-tokens-saved (fx+ total-tokens-saved r-saved))
                  (let ((round-obj
                         (hash ("depth" depth)
                               ("frontier_in" (length frontier))
                               ("candidates_expanded" n-cands)
                               ("accepted" r-accepted)
                               ("beam_kept" r-kept)
                               ("pruned" r-pruned)
                               ("cancelled_early" r-cancelled)
                               ("subtrees_avoided" avoided)
                               ("pin_radix_hits" pin-hits)
                               ("pin_cow_cached_tokens" pin-cached)
                               ("branch_radix_hits" r-branch-hits)
                               ("branch_cow_cached_tokens" r-branch-cached)
                               ("tokens_saved_by_pruning" r-saved)
                               ("branches" branch-objs))))
                    (set! round-summaries (cons round-obj round-summaries))
                    (when (procedure? on-round)
                      (on-round round-obj)))
                  (when (and (null? next-rounds) (pair? survivors))
                    (set! best-leaf (car survivors)))
                  (let ((next-frontier
                         (map (lambda (row)
                                (let* ((node-id (list-ref row 1))
                                       (full-prompt (list-ref row 2))
                                       (csid (list-ref row 3))
                                       (lineage (list-ref row 4))
                                       (score (list-ref row 6))
                                       (info (list-ref row 8))
                                       (text (cdr (assq 'text info))))
                                  (list node-id
                                        (string-append full-prompt text)
                                        csid
                                        score
                                        lineage)))
                              survivors)))
                    (round-loop (fx+ depth 1) next-rounds next-frontier)))))))
        (finally
          (%release-sessions-bottom-up! s sessions-by-depth)))
      (let* ((wall-ms (* (- (now-s) t0) 1000.0))
             (packed-waves-delta
              (fx- (atomic-fxbox-ref s.prefix-packed-waves (memory-order acquire)) packed-waves-0))
             (coalesced-rows-delta
              (fx- (atomic-fxbox-ref s.prefix-coalesced-rows (memory-order acquire)) coalesced-rows-0))
             (cuts-kept-delta
              (fx- (atomic-fxbox-ref s.joint-cuts-kept (memory-order acquire)) cuts-kept-0))
             (repairs-delta
              (fx- (atomic-fxbox-ref s.plan-repairs (memory-order acquire)) repairs-0))
             (winner-obj
              (and best-leaf
                   (let* ((binfo (list-ref best-leaf 8))
                          (b-avg (let ((p (assq 'avg-logprob binfo))) (if p (cdr p) 0.0))))
                     (hash ("id" (list-ref best-leaf 1))
                           ("lineage" (list-ref best-leaf 4))
                           ("score" (list-ref best-leaf 6))
                           ("avg_logprob" b-avg)
                           ("text" (cdr (assq 'text binfo))))))))
        (hash ("id" search-id)
              ("object" "kontinuum.tree_search")
              ("model" s.model-name)
              ("winner" (or winner-obj (void)))
              ("rounds" (reverse round-summaries))
              ("search_metrics"
               (hash ("depth" n-rounds)
                     ("total_branches_expanded" total-expanded)
                     ("total_branches_accepted" total-accepted)
                     ("total_branches_pruned" total-pruned)
                     ("total_branches_cancelled_early" total-cancelled-early)
                     ("subtrees_pruned_before_expansion" total-subtrees-avoided)
                     ("total_pin_radix_hits" total-pin-hits)
                     ("total_branch_radix_hits" total-branch-hits)
                     ("total_cow_cached_tokens" total-cow-cached)
                     ("tokens_saved_by_pruning" total-tokens-saved)
                     ("prefix_lineage_packing" s.prefix-pack?)
                     ("prefix_packed_waves" packed-waves-delta)
                     ("prefix_coalesced_rows" coalesced-rows-delta)
                     ("joint_cuts_kept" cuts-kept-delta)
                     ("plan_repairs" repairs-delta)
                     ("branches_repaired_and_survived" total-repaired-survived)
                     ("wall_ms" wall-ms)
                     ("batch_invariant_0ulp" s.linear-0ulp?)
                     ("live_cow_slabs" (c-kont-arena-live-blocks s.arena)))))))))
