;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for Constitutional Law 9B:
;;;   `reasoning/temporal-causality/epistemic-graph-query-engine.ss`

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine)

(export epistemic-graph-query-engine-pure-pbt-test)

(def (%mk-qnode id pid sub lv strat title tags props meta blangs bnames mat? mode br vs ve auth tenant raw l2 l1)
  (make-epistemic-org-node
    id pid sub lv strat title tags props meta blangs bnames mat?
    mode br vs ve 1 auth tenant raw l2 l1 '()))

(def (%build-query-index)
  (let* ((nodes
          (list
            (%mk-qnode "n-anc" #f "sub-a" 1 0 "Anchor Root" '("anchor" "core")
                       '(("owner" . "kernel")) '(("kind" . "spec")) '("scheme") '("anchor-blk") #t
                       +EPISTEMIC-MODE-COMMITTED+ 0 1 100 3 "tenant-q" 400 200 80)
            (%mk-qnode "n-a" "n-anc" "sub-a" 2 1 "Alpha Fact" '("alpha")
                       '(("tier" . "hot")) '(("stage" . "verify")) '("lean") '("alpha-blk") #t
                       +EPISTEMIC-MODE-COMMITTED+ 0 1 100 2 "tenant-q" 300 150 60)
            (%mk-qnode "n-b" "n-anc" "sub-a" 2 1 "Beta Bridge" '("beta")
                       '(("tier" . "warm")) '(("stage" . "verify")) '() '() #f
                       +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 "tenant-q" 260 120 50)
            (%mk-qnode "n-c" "n-a" "sub-a" 3 1 "Gamma Target" '("gamma")
                       '(("tier" . "cold")) '() '("quint") '("gamma-blk") #t
                       +EPISTEMIC-MODE-COMMITTED+ 0 1 100 2 "tenant-q" 280 140 55)
            (%mk-qnode "n-d" "n-b" "sub-a" 3 1 "Delta Side" '("delta")
                       '() '() '() '() #t
                       +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 "tenant-q" 220 100 40)
            (%mk-qnode "n-orth" #f "sub-b" 1 1 "Orthogonal Node" '("orth")
                       '(("scope" . "other")) '() '() '() #t
                       +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1 "tenant-q" 200 90 35)
            (%mk-qnode "n-ret" "n-anc" "sub-a" 2 1 "Retracted Ghost" '("ghost")
                       '() '() '() '() #t
                       +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ 0 1 100 1 "tenant-q" 180 80 30)
            (%mk-qnode "n-whatif" "n-anc" "sub-a" 2 2 "Branch WhatIf" '("whatif")
                       '() '() '() '() #t
                       +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ 7 1 100 1 "tenant-q" 160 70 25)))
         (edges
          (list
            ;; Diamond: n-anc -> n-a -> n-c AND n-anc -> n-b -> n-c (length 2 both ways)
            (make-epistemic-lateral-edge "n-anc" "n-a" 'causes +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1)
            (make-epistemic-lateral-edge "n-anc" "n-b" 'supports +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1)
            (make-epistemic-lateral-edge "n-a" "n-c" 'depends-on +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1)
            (make-epistemic-lateral-edge "n-b" "n-c" 'causes +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1)
            ;; Extra hop n-c -> n-d
            (make-epistemic-lateral-edge "n-c" "n-d" 'after +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1)
            ;; Contradiction + supersedes edges (non-causal for cycle detector, verbatim L3)
            (make-epistemic-lateral-edge "n-a" "n-d" 'contradicts +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1)
            (make-epistemic-lateral-edge "n-c" "n-a" 'supersedes +EPISTEMIC-MODE-COMMITTED+ 0 1 100 1)
            ;; Retracted reverse edge n-c -> n-anc (MUST be ignored by causal-path & MVCC!)
            (make-epistemic-lateral-edge "n-c" "n-anc" 'causes +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ 0 1 100 1)))
         (ht (make-hash-table)))
    (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) nodes)
    (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges ht))))

(def epistemic-graph-query-engine-pure-pbt-test
  (test-suite "epistemic-graph-query-engine-pure-pbt-test"
    (test-case "lateral-reach-ids enforces direction, hop-cap clamping, MVCC visibility, and verbatim crit set"
      (let* ((idx (%build-query-index))
             (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-q" 2))
             (ctx1 (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-q" 1)))
        ;; Outgoing 1 hop from n-anc: reaches n-anc, n-a, n-b; n-b is unmaterialized -> in crit!
        (let-values (((r1 c1) (epistemic-index-lateral-reach-ids idx ctx '("n-anc" "n-ret") '() 1 direction: 'outgoing)))
          (check (and (member "n-anc" r1) (member "n-a" r1) (member "n-b" r1) #t) => #t)
          (check (member "n-c" r1) => #f)
          (check (member "n-ret" r1) => #f)
          (check (and (member "n-b" c1) #t) => #t))
        ;; Incoming 1 hop into n-c along '(depends-on): only n-a + n-c
        (let-values (((rin _cin) (epistemic-index-lateral-reach-ids idx ctx '("n-c") '(depends-on) 1 direction: 'incoming)))
          (check (and (member "n-c" rin) (member "n-a" rin) #t) => #t)
          (check (member "n-b" rin) => #f))
        ;; ctx.max-hops clamps caller max-hops (5 -> 1)
        (let-values (((rclamped _cc) (epistemic-index-lateral-reach-ids idx ctx1 '("n-anc") '(causes supports) 5 direction: 'outgoing)))
          (check (member "n-c" rclamped) => #f))
        ;; Contradicts edge marks target critical (requires verbatim L3)
        (let-values (((rboth cboth) (epistemic-index-lateral-reach-ids idx ctx '("n-a") '(contradicts) 1 direction: 'both)))
          (check (and (member "n-d" rboth) (member "n-d" cboth) #t) => #t))))

    (test-case "bidirectional-shortest-path finds all diamond shortest witnesses and respects direction/hop cap"
      (let* ((idx (%build-query-index))
             (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-q" 4)))
        ;; 0-hop self meeting
        (check (epistemic-index-bidirectional-shortest-path idx ctx '("n-a") '("n-a") '() 2) => '("n-a"))
        ;; Outgoing diamond n-anc -> {n-a, n-b} -> n-c (length 2): includes BOTH n-a and n-b, excludes n-d
        (let ((w-out (epistemic-index-bidirectional-shortest-path
                       idx ctx '("n-anc") '("n-c") '(causes supports depends-on) 3 direction: 'outgoing)))
          (check (and (member "n-anc" w-out) (member "n-a" w-out) (member "n-b" w-out) (member "n-c" w-out) #t) => #t)
          (check (member "n-d" w-out) => #f))
        ;; Reverse outgoing n-c -> n-anc has NO live path (retracted edge skipped!)
        (check (epistemic-index-bidirectional-shortest-path
                 idx ctx '("n-c") '("n-anc") '(causes supports depends-on) 3 direction: 'outgoing)
               => '())
        ;; Incoming n-c <- n-anc succeeds
        (let ((w-in (epistemic-index-bidirectional-shortest-path
                      idx ctx '("n-c") '("n-anc") '(causes supports depends-on) 3 direction: 'incoming)))
          (check (and (member "n-anc" w-in) (member "n-c" w-in) #t) => #t))
        ;; Hop cap 1 too short for 2-hop path
        (check (epistemic-index-bidirectional-shortest-path
                 idx ctx '("n-anc") '("n-c") '(causes supports depends-on) 1 direction: 'outgoing)
               => '())
        ;; 3-hop path n-anc -> n-d in 'both mode
        (let ((w-3 (epistemic-index-bidirectional-shortest-path
                     idx ctx '("n-anc") '("n-d") '(causes supports depends-on after) 3 direction: 'both)))
          (check (and (member "n-anc" w-3) (member "n-d" w-3) #t) => #t))))

    (test-case "unified-dred-cone and has-causal-path? enforce causal closure and exclude retracted/non-causal"
      (let* ((idx (%build-query-index))
             (cone (epistemic-index-unified-dred-cone idx '("n-a" "n-a"))))
        (check (and (member "n-a" cone) (member "n-c" cone) (member "n-d" cone) #t) => #t)
        (check (member "n-orth" cone) => #f)
        (check (epistemic-index-has-causal-path? idx "n-anc" "n-anc") => #t)
        (check (epistemic-index-has-causal-path? idx "n-anc" "n-d") => #t)
        (check (epistemic-index-has-causal-path? idx "n-c" "n-anc") => #f)
        (check (epistemic-index-has-causal-path? idx "n-a" "n-orth") => #f)))

    (test-case "sexpr-select covers every indexed leaf, boolean combinator, lateral op, and fallback predicate"
      (let* ((idx (%build-query-index))
             (ctx (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-q" 4))
             (ctx-w (make-epistemic-mvcc-query-ctx 10 10 7 "tenant-q" 4)))
        (check (epistemic-index-sexpr-select-node-ids idx '(none) ctx) => '())
        (check (epistemic-index-sexpr-select-node-ids idx 'not-a-pair ctx) => '())
        (check (fx>= (length (epistemic-index-sexpr-select-node-ids idx '(any) ctx)) 6) => #t)
        (check (epistemic-index-sexpr-select-node-ids idx '(id "n-a") ctx) => '("n-a"))
        (check (epistemic-index-sexpr-select-node-ids idx '(id "n-ret") ctx) => '())
        (check (epistemic-index-sexpr-select-node-ids idx '(id 123) ctx) => '())
        (check (length (epistemic-index-sexpr-select-node-ids idx '(id-in ("n-a" "n-b" "n-ret")) ctx)) => 2)
        (check (epistemic-index-sexpr-select-node-ids idx '(subtree "sub-b") ctx) => '("n-orth"))
        (check (epistemic-index-sexpr-select-node-ids idx '(stratum 0) ctx) => '("n-anc"))
        (check (epistemic-index-sexpr-select-node-ids idx '(tag "ALPHA") ctx) => '("n-a"))
        (check (epistemic-index-sexpr-select-node-ids idx '(prop "tier" "hot") ctx) => '("n-a"))
        (check (epistemic-index-sexpr-select-node-ids idx '(prop-exists "owner") ctx) => '("n-anc"))
        (check (epistemic-index-sexpr-select-node-ids idx '(meta "kind" "spec") ctx) => '("n-anc"))
        (check (epistemic-index-sexpr-select-node-ids idx '(babel-lang "lean") ctx) => '("n-a"))
        (check (epistemic-index-sexpr-select-node-ids idx '(babel-name "gamma-blk") ctx) => '("n-c"))
        (check (epistemic-index-sexpr-select-node-ids idx '(babel-has-results? #f) ctx) => '("n-b"))
        (check (member "n-whatif" (epistemic-index-sexpr-select-node-ids idx (list 'epistemic-mode +EPISTEMIC-MODE-EPHEMERAL-WHATIF+) ctx-w))
               => '("n-whatif"))
        (check (member "n-whatif" (epistemic-index-sexpr-select-node-ids idx '(branch-id 7) ctx-w))
               => '("n-whatif"))
        (check (fx>= (length (epistemic-index-sexpr-select-node-ids idx '(valid-at 50) ctx)) 6) => #t)
        (check (member "n-a" (epistemic-index-sexpr-select-node-ids idx '(has-contradiction) ctx)) => '("n-a" "n-d"))
        (check (and (member "n-c" (epistemic-index-sexpr-select-node-ids idx '(has-superseder) ctx)) #t) => #t)
        ;; Boolean combinators & residual predicates
        (check (fx>= (length (epistemic-index-sexpr-select-node-ids idx '(and) ctx)) 6) => #t)
        (check (epistemic-index-sexpr-select-node-ids idx '(and (subtree "sub-a") (tag "alpha") (title-contains "Alpha")) ctx)
               => '("n-a"))
        (check (epistemic-index-sexpr-select-node-ids idx '(and (or (id "n-a") (id "n-b")) (tag "beta")) ctx)
               => '("n-b"))
        (check (epistemic-index-sexpr-select-node-ids idx '(and (title-contains "Gamma")) ctx)
               => '("n-c"))
        (check (epistemic-index-sexpr-select-node-ids idx '(not) ctx) => '())
        (check (member "n-orth" (epistemic-index-sexpr-select-node-ids idx '(not (subtree "sub-a")) ctx))
               => '("n-orth"))
        ;; Lateral hoisted operators (both valid and malformed short-arity)
        (check (epistemic-index-sexpr-select-node-ids idx '(lateral-reach (id "n-a")) ctx) => '())
        (check (and (member "n-c" (epistemic-index-sexpr-select-node-ids idx '(lateral-outgoing (id "n-a") (depends-on) 1) ctx)) #t) => #t)
        (check (and (member "n-anc" (epistemic-index-sexpr-select-node-ids idx '(lateral-incoming (id "n-a") (causes) 1) ctx)) #t) => #t)
        (check (epistemic-index-sexpr-select-node-ids idx '(lateral-path (id "n-anc") (id "n-c")) ctx) => '())
        (check (and (member "n-b" (epistemic-index-sexpr-select-node-ids idx '(lateral-path (id "n-anc") (id "n-c") (causes supports depends-on) 2) ctx)) #t) => #t)
        ;; Fallback predicate + select-with-stats
        (let-values (((ids _st) (epistemic-index-sexpr-select-with-stats idx '(title-contains "Orthogonal") ctx)))
          (check ids => '("n-orth")))))

    (test-case "plan-surgical-lateral-bridge stratifies L3/L2/L1/excised and gates whatif writeback"
      (let* ((idx (%build-query-index))
             (ctx0 (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-q" 2))
             (ctxw (make-epistemic-mvcc-query-ctx 10 10 7 "tenant-q" 2))
             (plan0 (epistemic-index-plan-surgical-lateral-bridge idx ctx0 '(id "n-a") max-hops: 1))
             ;; Non-critical `depends-on` places materialized witness `n-c` strictly into tier `L2`
             (plan-l2 (epistemic-index-plan-surgical-lateral-bridge idx ctx0 '(id "n-a") lateral-rels: '(depends-on) max-hops: 1))
             (planw (epistemic-index-plan-surgical-lateral-bridge idx ctxw '(id "n-a") max-hops: 1)))
        (check (epistemic-surgical-bridge-plan-admitted? plan0) => #t)
        (check (epistemic-surgical-bridge-plan-focal-ids plan0) => '("n-a"))
        (check (and (member "n-orth" (epistemic-surgical-bridge-plan-folded-sibling-ids plan0)) #t) => #t)
        (check (and (member "n-ret" (epistemic-surgical-bridge-plan-excised-mvcc-ids plan0)) #t) => #t)
        (check (epistemic-surgical-bridge-plan-whatif-zero-copy-base? plan0) => #f)
        (check (epistemic-surgical-bridge-plan-committed-writeback-ok? plan0) => #t)
        ;; Exact projected-bytes on `plan-l2` verifies L2 witness `n-c` uses `min(l2=140, raw=280)=140`
        ;; (400 + 300 + 50 + 140 + 40 + 35 = 965; `fxmax` mutant yields 1105).
        (check (cdr (assoc "n-c" (epistemic-surgical-bridge-plan-tier-by-id plan-l2))) => 'L2)
        (check (epistemic-surgical-bridge-plan-projected-bytes plan-l2) => 965)
        (check (fx<= (epistemic-surgical-bridge-plan-projected-bytes plan0)
                     (epistemic-surgical-bridge-plan-raw-bytes plan0)) => #t)
        (check (epistemic-surgical-bridge-plan-whatif-zero-copy-base? planw) => #t)
        (check (epistemic-surgical-bridge-plan-committed-writeback-ok? planw) => #f)))))
